/// Bounded sampling and conservative fallback choices for reading an observed wager.
public enum BettingRangeRules {
    /// Maximum independent policy decisions per concrete holding.
    public static let samplesPerHand = 8
    /// Keep work bounded even for broad, strong opponents whose own decisions use more samples.
    /// This yields eight beginner, four regular, or two strong queries after the flop.
    public static let maximumEquitySamplesPerHand = 128
    /// Accept bets at least this close in pot fractions to the observed size.
    public static let sizeTolerance = 0.15
    /// Fewer than two full-weight combinations is too little evidence for coaching.
    public static let minimumTotalWeight = 2.0
    /// Use the strongest quarter of the prior when the observed action is too unlikely.
    public static let fallbackShare = 0.25
}

/// Public evidence of a decision, captured before applying it. Private cards are discarded.
public struct PolicyObservation: Sendable {
    public let context: PolicyContext
    public let action: PlayerAction

    /// Stores a placeholder holding so the observed player's real cards cannot affect inference.
    public init(context: PolicyContext, action: PlayerAction) throws {
        let placeholder = Array(Deck().cards.filter { !context.board.contains($0) }.prefix(PokerRules.holeCards))
        self.context = try context.holding(placeholder)
        self.action = action
    }
}

/// Weighted physical holdings and an explicit record of whether evidence was too thin.
public struct BettingRangeResult: Equatable, Sendable {
    public let combinations: [WeightedCombination]
    public let usedFallback: Bool
    public let conditionedOnAction: Bool
    public var opponent: EquityOpponent { .weighted(combinations) }

    /// Describes a supplied public distribution and how it was inferred.
    public init(combinations: [WeightedCombination], usedFallback: Bool, conditionedOnAction: Bool) {
        self.combinations = combinations
        self.usedFallback = usedFallback
        self.conditionedOnAction = conditionedOnAction
    }

    /// The description always matches the hands actually used in the calculation.
    public func assumption(name: String) -> String {
        if usedFallback { return "Against the stronger hands \(name) usually plays." }
        if conditionedOnAction { return "Against the hands \(name) would bet this way." }
        return "Against the hands \(name) usually plays."
    }
}

extension RuleBasedPolicy {
    /// Queries the unchanged policy in the exact public state of the observed bet or raise.
    /// A preflop observation conditions the starting prior where action distinguishes holdings.
    /// Nothing here sees actual opponent cards, mutates a policy, or consumes the game's RNG.
    public func bettingRange(
        for position: Position, context: PolicyContext, action: PlayerAction,
        excluding humanCards: [Card], preflop: PolicyObservation? = nil,
        seed: UInt64
    ) throws -> BettingRangeResult {
        var random = SeededGenerator(seed: seed)
        let playing = playingRange(for: position).combinations(excluding: context.board + humanCards)
        guard wager(action, context: context) != nil else {
            return .init(combinations: playing, usedFallback: false, conditionedOnAction: false)
        }
        var prior =
            context.state == .preflop
            ? preflopPlayingRange(in: context).combinations(excluding: context.board + humanCards) : playing
        var nominalPrior = prior
        if let preflop, context.state != .preflop {
            nominalPrior = preflopPlayingRange(in: preflop.context).combinations(excluding: context.board + humanCards)
            prior = try preflopHands(observation: preflop, excluding: context.board + humanCards, using: &random)
        }
        let emptyPrior = prior.isEmpty
        if emptyPrior { prior = nominalPrior }
        let observation = try PolicyObservation(context: context, action: action)
        let inferred = try weighted(prior, observation: observation, using: &random)
        if !emptyPrior, inferred.reduce(0, { $0 + $1.weight }) >= BettingRangeRules.minimumTotalWeight {
            return .init(combinations: inferred, usedFallback: false, conditionedOnAction: true)
        }
        // An impossible size is not evidence for random weak hands. State the conservative
        // fallback explicitly instead of presenting it as a successful action inference.
        let ranked = try prior.enumerated().map { index, combo in
            let value = context.board.isEmpty ? nil : try HandEvaluator.evaluate(combo.cards + context.board)
            return (index, combo, value)
        }.sorted { left, right in
            if context.board.isEmpty {
                let leftPercentile = startingPercentile(cards: left.1.cards)
                let rightPercentile = startingPercentile(cards: right.1.cards)
                if leftPercentile != rightPercentile { return leftPercentile < rightPercentile }
            }
            if left.2 == right.2 { return left.0 < right.0 }
            return left.2! > right.2!
        }
        let count = Int((Double(ranked.count) * BettingRangeRules.fallbackShare).rounded(.up))
        return .init(combinations: ranked.prefix(count).map { $0.1 }, usedFallback: true, conditionedOnAction: true)
    }

    /// Seat, preflop, and optional flop action-conditioned prior from public evidence only.
    public func startingHands(
        for position: Position, board: [Card], preflop: PolicyObservation?,
        flop: PolicyObservation? = nil, seed: UInt64
    ) throws -> [WeightedCombination] {
        var random = SeededGenerator(seed: seed)
        var prior: [WeightedCombination]
        if let preflop {
            prior = try preflopHands(observation: preflop, excluding: board, using: &random)
        } else {
            prior = playingRange(for: position).combinations(excluding: board)
        }
        if let flop, wager(flop.action, context: flop.context) != nil,
            !prior.isEmpty, board.count >= PokerRules.turnBoardCards
        {
            let narrowed = try weighted(prior, observation: flop, using: &random)
            if narrowed.reduce(0, { $0 + $1.weight }) >= BettingRangeRules.minimumTotalWeight {
                prior = narrowed
            }
        }
        return prior
    }

    private func preflopHands<Generator: RandomNumberGenerator>(
        observation: PolicyObservation, excluding cards: [Card],
        using random: inout Generator
    ) throws -> [WeightedCombination] {
        try weighted(
            preflopPlayingRange(in: observation.context).combinations(excluding: cards),
            observation: observation, using: &random)
    }

    private func weighted<Generator: RandomNumberGenerator>(
        _ prior: [WeightedCombination], observation: PolicyObservation,
        using random: inout Generator
    ) throws -> [WeightedCombination] {
        // Human cards only block the candidate holdings above. They must not enter the
        // opponent's own win estimate: that player has never seen the human's private cards.
        let sampler = PolicyEquitySampler(
            board: observation.context.board,
            opponents: opponentAssumptions(in: observation.context))
        let repetitions =
            observation.context.state == .preflop
            ? BettingRangeRules.samplesPerHand
            : min(
                BettingRangeRules.samplesPerHand, max(1, BettingRangeRules.maximumEquitySamplesPerHand / skill.samples))
        return try prior.compactMap { combo in
            let context = try observation.context.holding(combo.cards)
            var matches = 0
            for _ in 0..<repetitions {
                let proposed = self.action(in: context, estimate: sampler, using: &random)
                if comparable(proposed, observation.action, context: context) { matches += 1 }
            }
            guard matches > 0 else { return nil }
            return WeightedCombination(
                cards: combo.cards,
                weight: combo.weight * Double(matches) / Double(repetitions))
        }
    }

    private func comparable(_ proposed: PlayerAction, _ observed: PlayerAction, context: PolicyContext) -> Bool {
        switch (proposed, observed) {
        case (.bet, .bet), (.raise, .raise):
            return wager(proposed, context: context)! + BettingRangeRules.sizeTolerance >= wager(
                observed, context: context)!
        case (.call, .call), (.check, .check): return true
        default: return false
        }
    }

    private func wager(_ action: PlayerAction, context: PolicyContext) -> Double? {
        let call = context.legalActions.callAmount ?? 0
        switch action {
        case .bet(let amount): return Double(amount) / Double(max(1, context.pot))
        case .raise(let total):
            return Double(total - context.seats[context.seat].streetBet - call) / Double(max(1, context.pot + call))
        default: return nil
        }
    }
}
