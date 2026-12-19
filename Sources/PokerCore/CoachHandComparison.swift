import Foundation

extension CoachExplanation {
    private static let tenths = 10.0
    public struct Comparison: Sendable {
        public let ahead: Double
        public let behind: Double
        public let source: String
        public let kinds: [String]
        /// A share in tenths, without claiming "10 in 10" or "0 in 10" from an estimate.
        private static func share(_ value: Double) -> String {
            let count = Int((value * tenths).rounded())
            if count >= Int(tenths) { return "Nearly all" }
            if count <= 0 { return "Almost none" }
            return "About \(count) in 10"
        }
        public var aheadSentence: String {
            let mostly = kinds.isEmpty || ahead * tenths < 0.5 ? "" : ", mostly " + kinds.joined(separator: ", or ")
            return "\(Self.share(ahead)) of \(source) are ahead of yours right now\(mostly)."
        }
        public var behindSentence: String { "\(Self.share(behind)) of \(source) are behind yours right now." }
    }
    public static func comparison(_ spot: CoachSpot) -> Comparison? {
        let context = spot.context
        guard let opponent = spot.relevantOpponent,
            let hero = try? HandEvaluator.evaluate(context.holeCards + context.board)
        else {
            return nil
        }
        let distribution: EquityOpponent
        if let supplied = spot.opponentHands {
            distribution = supplied
        } else if context.legalActions.callAmount == nil {
            distribution = .range(
                RuleBasedPolicy(personality: opponent.personality, skill: .regular).playingRange(for: opponent.position)
            )
        } else {
            return nil
        }
        let combinations: [WeightedCombination]
        switch distribution {
        case .weighted(let hands): combinations = hands
        case .range(let hands): combinations = hands.combinations(excluding: context.holeCards + context.board)
        case .exact(let cards): combinations = [WeightedCombination(cards: cards, weight: 1)]
        }
        var total = 0.0
        var ahead = 0.0
        var behind = 0.0
        var kinds: [String: Double] = [:]
        for combo in combinations
        where Set(combo.cards + context.holeCards + context.board).count == combo.cards.count + context.holeCards.count
            + context.board.count
        {
            guard let value = try? HandEvaluator.evaluate(combo.cards + context.board) else { continue }
            total += combo.weight
            if value < hero { behind += combo.weight }
            if value > hero {
                ahead += combo.weight
                let kind = strongerHandKind(value, hero: hero)
                kinds[kind, default: 0] += combo.weight
            }
        }
        guard total > 0 else { return nil }
        // The phrase is cut from the assumption actually used for the chance, so the two can never disagree.
        let stated = spot.assumption.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(
            in: CharacterSet(charactersIn: "."))
        let againstPrefix = "Against "
        let source: String
        if context.legalActions.callAmount == nil {
            source = "the hands \(opponent.name) usually plays"
        } else if stated.hasPrefix(againstPrefix) {
            source = String(stated.dropFirst(againstPrefix.count))
        } else {
            source = "the hands assumed for \(opponent.name)"
        }
        let ordered = kinds.keys.sorted { kinds[$0] == kinds[$1] ? $0 < $1 : kinds[$0]! > kinds[$1]! }
        let maximumKinds = 2
        return Comparison(
            ahead: ahead / total, behind: behind / total, source: source, kinds: Array(ordered.prefix(maximumKinds)))
    }

    /// Names only distinctions that explain how an opponent is ahead of the player's current hand.
    private static func strongerHandKind(_ value: HandValue, hero: HandValue) -> String {
        if value.category == .onePair {
            return
                value.tieBreakRanks.first == hero.tieBreakRanks.first
                ? "the same pair with a higher second card" : "a higher pair"
        } else if value.category == .flush {
            return "a made flush"
        } else if value.category >= .twoPair {
            return "two pair or better"
        } else {
            return "a higher card"
        }
    }
}
