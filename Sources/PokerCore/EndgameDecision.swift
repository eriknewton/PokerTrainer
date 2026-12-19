/// Only public betting events, deliberately excluding dealt cards, deck seeds and showdown data.
public struct EndgameHistory: Sendable {
    struct Action: Sendable {
        let seat: Int
        let street: HandState
        let action: PlayerAction
        let paid: Int
        let total: Int
    }
    let actions: [Action]
    public init(events: [HandEvent]) {
        actions = events.compactMap {
            guard case .action(let seat, let street, let action, let paid, let total) = $0 else { return nil }
            return Action(seat: seat, street: street, action: action, paid: paid, total: total)
        }
    }
}

/// Public street accounting and the clockwise two-player order, before adding assumed hands.
public struct EndgameRound: Sendable, Equatable {
    public let firstSeat: Int
    public let secondSeat: Int
    public let board: [Card]
    public let pot: Int
    public let stack: Int
    public let line: [EndgameAction]

    /// A previous turn can be reconstructed on the river only if the same two players
    /// took every action on it. Current folded seats' contributions and actions disqualify it.
    public init?(context: PolicyContext, history: EndgameHistory, street: HandState) {
        guard street == .turn || street == .river,
            street == context.state || (street == .turn && context.state == .river)
        else { return nil }
        let live = context.seats.indices.filter { !context.seats[$0].folded }
        guard live.count == TableRules.minimumSeats else { return nil }
        let actions = history.actions.filter { $0.street == street }
        guard actions.allSatisfy({ live.contains($0.seat) }),
            context.seats.indices.allSatisfy({ live.contains($0) || context.seats[$0].streetBet == 0 })
        else { return nil }
        let ordered = live.sorted {
            ($0 - context.button - 1 + context.seats.count) % context.seats.count
                < ($1 - context.button - 1 + context.seats.count) % context.seats.count
        }
        firstSeat = ordered[0]
        secondSeat = ordered[1]
        let previous = street != context.state
        if !previous {
            guard context.seat == ordered[actions.count % ordered.count],
                ordered.allSatisfy({ seat in
                    actions.filter { $0.seat == seat }.reduce(0) { $0 + $1.paid } == context.seats[seat].streetBet
                })
            else { return nil }
        }
        let stacks = ordered.map { seat in
            context.seats[seat].stack + context.seats[seat].streetBet
                + (previous ? actions.filter { $0.seat == seat }.reduce(0) { $0 + $1.paid } : 0)
        }
        guard stacks.allSatisfy({ $0 > 0 }) else { return nil }
        stack = stacks.min()!
        pot =
            context.pot - context.seats.reduce(0) { $0 + $1.streetBet }
            - (previous ? actions.reduce(0) { $0 + $1.paid } : 0)
        let boardCount = street == .turn ? PokerRules.turnBoardCards : PokerRules.riverBoardCards
        board = Array(context.board.prefix(boardCount))
        var line: [EndgameAction] = []
        for (offset, event) in actions.enumerated() {
            guard event.seat == ordered[offset % ordered.count] else { return nil }
            switch event.action {
            case .fold: line.append(.fold)
            case .check: line.append(.check)
            case .call: line.append(.call)
            case .bet: line.append(.bet(min(event.total, stack)))
            case .raise: line.append(.raise(to: min(event.total, stack)))
            }
        }
        self.line = line
        guard pot > 0 else { return nil }
    }

    public func spot(first: [WeightedCombination], second: [WeightedCombination]) -> EndgameSpot {
        .init(board: board, pot: pot, stack: stack, first: first, second: second, line: line)
    }
}

/// An accepted legal action and the public distribution of hands that choose its native choice.
public struct EndgameChoice: Sendable, Equatable {
    public let action: PlayerAction
    public let hands: [WeightedCombination]
}

/// Outcome including diagnostics; a nil choice means the caller must use its ordinary policy.
public struct EndgameAttempt: Sendable {
    public let qualified: Bool
    public let choice: EndgameChoice?
    public let longestSolveSeconds: Double
}

/// Solver evaluation of a hero turn or river decision, including exact EV loss in big blinds.
public struct SolverSpotAdvice: Sendable, Equatable, Codable {
    public let bestActionLabel: String
    public let bestFrequency: Double
    public let playedFrequency: Double
    public let evLossBB: Double
    public let bestEVBB: Double
    public let playedEVBB: Double
    public let reusedCache: Bool

    public init(
        bestActionLabel: String, bestFrequency: Double, playedFrequency: Double,
        evLossBB: Double, bestEVBB: Double, playedEVBB: Double, reusedCache: Bool
    ) {
        self.bestActionLabel = bestActionLabel
        self.bestFrequency = bestFrequency
        self.playedFrequency = playedFrequency
        self.evLossBB = evLossBB
        self.bestEVBB = bestEVBB
        self.playedEVBB = playedEVBB
        self.reusedCache = reusedCache
    }
}

/// Pure public-information assembly, choice sampling, and legal-action translation.
public enum EndgameDecision {
    /// Whose hands a player is given when their own model never takes the action they took before the flop.
    static let looseCaller = RuleBasedPolicy(personality: .callsALot, skill: .regular)

    /// Stable inference sampling keeps a street's starting assumptions independent of decision RNG.
    public static let priorSeed: UInt64 = 0xE0D6A4E

    public static func qualifies(
        context: PolicyContext, policy: RuleBasedPolicy,
        history: EndgameHistory
    ) -> Bool {
        (policy.personality == .solid || policy.personality.isPro) && policy.skill == .strong
            && EndgameRound(context: context, history: history, street: context.state) != nil
    }

    /// Never consumes the caller's generator unless a complete, legal choice is accepted.
    public static func attempt<R: RandomNumberGenerator>(
        engine: (any EndgameEngine)?, context: PolicyContext,
        policy: RuleBasedPolicy, policies: [Int: RuleBasedPolicy], preflop: [Int: PolicyObservation],
        flop: [Int: PolicyObservation] = [:], history: EndgameHistory, using random: inout R
    ) -> EndgameAttempt {
        guard let engine, qualifies(context: context, policy: policy, history: history),
            let round = EndgameRound(context: context, history: history, street: context.state)
        else {
            return .init(qualified: false, choice: nil, longestSolveSeconds: 0)
        }
        var longest = 0.0
        do {
            var spot = try startingSpot(round, context: context, policies: policies, preflop: preflop, flop: flop)
            if context.state == .river,
                let turn = EndgameRound(context: context, history: history, street: .turn),
                turn.firstSeat == round.firstSeat, turn.secondSeat == round.secondSeat,
                turn.line.last == .call || turn.line.suffix(TableRules.minimumSeats) == [.check, .check]
            {
                // A failed turn inference is local: the river still uses its seat-and-preflop prior.
                if let request = try? EndgameCodec.encode(
                    startingSpot(turn, context: context, policies: policies, preflop: preflop, flop: flop),
                    tuning: .init(street: .turn)),
                    let answer = try? EndgameCodec.decode(engine.query(request))
                {
                    longest = max(longest, answer.seconds)
                    let first = unblocked(answer.first, board: round.board)
                    let second = unblocked(answer.second, board: round.board)
                    if answer.node == .chance, !first.isEmpty, !second.isEmpty {
                        spot.first =
                            round.firstSeat == context.seat ? includingOwnHand(context.holeCards, in: first) : first
                        spot.second =
                            round.secondSeat == context.seat ? includingOwnHand(context.holeCards, in: second) : second
                    }
                }
            }
            let request = try EndgameCodec.encode(spot, tuning: .init(street: context.state))
            let answer = try EndgameCodec.decode(engine.query(request))
            longest = max(longest, answer.seconds)
            let side: EndgameActor = context.seat == round.firstSeat ? .first : .second
            let choice = try choose(
                answer, actor: side, cards: context.holeCards, legal: context.legalActions,
                persona: policy.personality.isPro ? policy : nil, context: context, using: &random)
            return .init(qualified: true, choice: choice, longestSolveSeconds: longest)
        } catch {
            // A failed calculation must cost strength, never correctness. The generator has
            // not advanced, so the ordinary policy draws exactly as it would without an engine.
            return .init(qualified: true, choice: nil, longestSolveSeconds: longest)
        }
    }

    /// Evaluates Hero's heads-up turn or river decision against the endgame solver, returning exact
    /// solver frequencies and EV loss in big blinds (or nil if the spot does not qualify or fails).
    public static func evaluateHeroSpot(
        engine: (any EndgameEngine)?, context: PolicyContext, played: PlayerAction,
        policies: [Int: RuleBasedPolicy], preflop: [Int: PolicyObservation],
        flop: [Int: PolicyObservation] = [:], history: EndgameHistory
    ) -> SolverSpotAdvice? {
        guard let engine,
            let round = EndgameRound(context: context, history: history, street: context.state)
        else { return nil }
        do {
            var spot = try startingSpot(round, context: context, policies: policies, preflop: preflop, flop: flop)
            if context.state == .river,
                let turn = EndgameRound(context: context, history: history, street: .turn),
                turn.firstSeat == round.firstSeat, turn.secondSeat == round.secondSeat,
                turn.line.last == .call || turn.line.suffix(TableRules.minimumSeats) == [.check, .check]
            {
                if let request = try? EndgameCodec.encode(
                    startingSpot(turn, context: context, policies: policies, preflop: preflop, flop: flop),
                    tuning: .init(street: .turn)),
                    let answer = try? EndgameCodec.decode(engine.query(request))
                {
                    let first = unblocked(answer.first, board: round.board)
                    let second = unblocked(answer.second, board: round.board)
                    if answer.node == .chance, !first.isEmpty, !second.isEmpty {
                        spot.first =
                            round.firstSeat == context.seat ? includingOwnHand(context.holeCards, in: first) : first
                        spot.second =
                            round.secondSeat == context.seat ? includingOwnHand(context.holeCards, in: second) : second
                    }
                }
            }
            let request = try EndgameCodec.encode(spot, tuning: .init(street: context.state))
            let answer = try EndgameCodec.decode(engine.query(request))
            let side: EndgameActor = context.seat == round.firstSeat ? .first : .second
            guard answer.node == .decision, answer.actor == side,
                let row = answer.strategy.first(where: { Set($0.cards) == Set(context.holeCards) }),
                let evs = row.expectedValues, evs.count == answer.actions.count, !evs.isEmpty
            else { return nil }
            let bestIndex = evs.indices.max(by: { evs[$0] < evs[$1] }) ?? 0
            let playedIndex = closestActionIndex(played: played, actions: answer.actions, legal: context.legalActions)
            let big = Double(max(1, context.bigBlind))
            let bestEV = evs[bestIndex]
            let playedEV = evs[playedIndex]
            let lossBB = max(0, (bestEV - playedEV) / big)
            return SolverSpotAdvice(
                bestActionLabel: actionLabel(answer.actions[bestIndex], legal: context.legalActions),
                bestFrequency: row.probabilities[bestIndex],
                playedFrequency: row.probabilities[playedIndex],
                evLossBB: lossBB,
                bestEVBB: bestEV / big,
                playedEVBB: playedEV / big,
                reusedCache: !answer.solved)
        } catch {
            return nil
        }
    }

    private static func closestActionIndex(
        played: PlayerAction, actions: [EndgameAction], legal: LegalActions
    ) -> Int {
        if let exact = actions.firstIndex(where: { map($0, legal: legal) == played }) { return exact }
        switch played {
        case .fold:
            return actions.firstIndex(of: .fold) ?? 0
        case .check:
            return actions.firstIndex(of: .check) ?? 0
        case .call:
            return actions.firstIndex(of: .call) ?? 0
        case .bet(let amount), .raise(let amount):
            let wagers = actions.enumerated().compactMap { index, action -> (Int, Int)? in
                switch action {
                case .bet(let n), .raise(let n), .allIn(let n): return (index, abs(n - amount))
                default: return nil
                }
            }
            return wagers.min(by: { $0.1 < $1.1 })?.0 ?? 0
        }
    }

    private static func actionLabel(_ action: EndgameAction, legal: LegalActions) -> String {
        switch action {
        case .fold: return legal.canCheck ? "Check" : "Fold"
        case .check: return "Check"
        case .call: return "Call"
        case .bet(let amount): return "Bet \(amount)"
        case .raise(let amount): return "Raise to \(amount)"
        case .allIn(let amount): return "All-in (\(amount))"
        }
    }

    /// Public priors are assembled independently of the caller's decision generator.
    private static func startingSpot(
        _ round: EndgameRound, context: PolicyContext, policies: [Int: RuleBasedPolicy],
        preflop: [Int: PolicyObservation], flop: [Int: PolicyObservation] = [:]
    ) throws -> EndgameSpot {
        func hands(_ seat: Int) throws -> [WeightedCombination] {
            guard let model = policies[seat] else { throw EndgameError.unusableAnswer }
            // Privacy invariant: only public board cards block these priors. No other
            // player's actual cards can affect this request, even through observations.
            func assumed(
                _ model: RuleBasedPolicy, _ observation: PolicyObservation?, _ flopObs: PolicyObservation?
            ) throws -> [WeightedCombination] {
                listable(
                    try model.startingHands(
                        for: context.seats[seat].position, board: round.board,
                        preflop: observation, flop: flopObs, seed: priorSeed))
            }
            var prior = try assumed(model, preflop[seat], flop[seat])
            // A player can do something before the flop that their model never does (most often
            // the human just calling where a solid player raises or folds), which leaves no hands.
            // Such a player is read as a loose caller instead, and failing that as anyone who
            // plays the seat at all: wider assumptions, never an empty list.
            if prior.isEmpty { prior = try assumed(looseCaller, preflop[seat], flop[seat]) }
            if prior.isEmpty { prior = try assumed(looseCaller, nil, nil) }
            return seat == context.seat ? includingOwnHand(context.holeCards, in: prior) : prior
        }
        return try round.spot(first: hands(round.firstSeat), second: hands(round.secondSeat))
    }

    /// Fits assumed hands to what a request may carry (`first` and `second` in Solver/PROTOCOL.md):
    /// weights at most 1, and nothing lighter than the smallest weight the text format can express.
    /// Hands a player almost never holds after their action before the flop are dropped here rather
    /// than failing the whole request; relative weights among the rest are unchanged.
    public static func listable(_ hands: [WeightedCombination]) -> [WeightedCombination] {
        let heaviest = hands.map(\.weight).filter(\.isFinite).max() ?? 0
        let scale = heaviest > 1 ? 1 / heaviest : 1
        return hands.compactMap { hand in
            let weight = hand.weight * scale
            return weight.isFinite && weight >= EndgameCodec.minimumWeight
                ? .init(cards: hand.cards, weight: min(weight, 1)) : nil
        }
    }

    /// Injects an absent own holding at the wire minimum weight so the actor always gets a strategy
    /// row without distorting equilibrium range weights when surviving turn->river combos are small.
    public static func includingOwnHand(_ cards: [Card], in hands: [WeightedCombination]) -> [WeightedCombination] {
        hands.contains { Set($0.cards) == Set(cards) }
            ? hands : hands + [.init(cards: cards, weight: EndgameCodec.minimumWeight)]
    }

    private static func unblocked(_ hands: [WeightedCombination], board: [Card]) -> [WeightedCombination] {
        hands.filter { Set($0.cards).isDisjoint(with: board) }
    }

    public static func choose<R: RandomNumberGenerator>(
        _ answer: EndgameAnswer, actor: EndgameActor,
        cards: [Card], legal: LegalActions,
        persona: RuleBasedPolicy? = nil, context: PolicyContext? = nil,
        using random: inout R
    ) throws -> EndgameChoice {
        guard answer.node == .decision, answer.actor == actor,
            let row = answer.strategy.first(where: { Set($0.cards) == Set(cards) })
        else { throw EndgameError.unusableAnswer }
        var trial = random
        let probabilities = tiltedProbabilities(
            row.probabilities, actions: answer.actions, persona: persona, context: context)
        let total = probabilities.reduce(0, +)
        guard total > 0 else { throw EndgameError.unusableAnswer }
        let ticket = Double.random(in: 0..<total, using: &trial)
        var cumulative = 0.0
        let chosenIndex =
            probabilities.indices.first(where: {
                cumulative += probabilities[$0]
                return ticket < cumulative
            }) ?? probabilities.lastIndex(where: { $0 > 0 })
        guard let index = chosenIndex, let action = map(answer.actions[index], legal: legal)
        else { throw EndgameError.unusableAnswer }
        let listed = actor == .first ? answer.first : answer.second
        let rows = Dictionary(
            uniqueKeysWithValues: answer.strategy.map {
                ($0.cards.reduce(UInt64(0)) { $0 | $1.identityBit }, $0.probabilities)
            })
        let hands = listed.compactMap { hand -> WeightedCombination? in
            guard let probabilities = rows[hand.mask] else { return nil }
            let weight = hand.weight * probabilities[index]
            return weight > 0 ? .init(cards: hand.cards, weight: weight) : nil
        }
        guard !hands.isEmpty else { throw EndgameError.unusableAnswer }
        random = trial
        return .init(action: action, hands: hands)
    }

    /// Gently tilts solver-approved mixed strategies (>= 5% weight) toward a Pro's persona and read
    /// without ever introducing 0%-frequency solver blunders.
    private static func tiltedProbabilities(
        _ base: [Double], actions: [EndgameAction], persona: RuleBasedPolicy?, context: PolicyContext?
    ) -> [Double] {
        guard let persona, persona.personality.isPro, let context else { return base }
        let pot = Double(max(1, context.pot))
        let streetRate: KeyPath<PlayerRead, PlayerRead.Rate> =
            context.state == .turn ? \.foldsToTurnBet : \.foldsToRiverBet
        let population = context.state == .turn ? PopulationHabits.foldsToTurnBet : PopulationHabits.foldsToRiverBet
        let foldTilt = min(
            1.35,
            max(
                0.75,
                persona.readFactor(
                    streetRate, population: population, trust: PopulationHabits.trustPostflop, context: context)))
        var adjusted = base
        for (index, action) in actions.enumerated() where base[index] >= 0.05 {
            var multiplier = 1.0
            switch action {
            case .bet(let amount), .raise(let amount), .allIn(let amount):
                multiplier *= foldTilt
                let ratio = Double(amount) / pot
                if persona.personality == .relentless && ratio >= 0.9 { multiplier *= 1.25 }
                if persona.personality == .needler && ratio <= 0.45 { multiplier *= 1.25 }
                if persona.personality == .bully { multiplier *= 1.15 }
            case .check, .call:
                if persona.personality == .trapper && context.state == .turn { multiplier *= 1.25 }
            case .fold:
                break
            }
            adjusted[index] *= multiplier
        }
        return adjusted
    }

    public static func map(_ action: EndgameAction, legal: LegalActions) -> PlayerAction? {
        func clamp(_ amount: Int, _ bounds: ClosedRange<Int>) -> Int {
            min(bounds.upperBound, max(bounds.lowerBound, amount))
        }
        let result: PlayerAction?
        switch action {
        case .fold: result = legal.canCheck ? .check : .fold
        case .check: result = .check
        case .call: result = .call
        case .bet(let amount): result = legal.betRange.map { .bet(clamp(amount, $0)) }
        case .raise(let amount): result = legal.raiseRange.map { .raise(to: clamp(amount, $0)) }
        case .allIn:
            if let bounds = legal.betRange {
                result = .bet(bounds.upperBound)
            } else if let bounds = legal.raiseRange {
                result = .raise(to: bounds.upperBound)
            } else {
                result = legal.callAmount != nil ? .call : nil
            }
        }
        // Legality invariant: no translated native choice reaches the table without this check.
        guard let result, legal.contains(result) else { return nil }
        return result
    }
}
