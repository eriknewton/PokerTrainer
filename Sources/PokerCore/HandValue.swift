/// Poker hand categories in ascending strength. A royal flush is an ace-high straight flush.
public enum HandCategory: Int, CaseIterable, Hashable, Sendable, Comparable, CustomStringConvertible {
    case highCard, onePair, twoPair, threeOfAKind, straight, flush, fullHouse, fourOfAKind, straightFlush

    /// Compares category strength, ignoring the ranks within a category.
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The category's plain-English name.
    public var description: String {
        switch self {
        case .highCard: "High card"
        case .onePair: "One pair"
        case .twoPair: "Two pair"
        case .threeOfAKind: "Three of a kind"
        case .straight: "Straight"
        case .flush: "Flush"
        case .fullHouse: "Full house"
        case .fourOfAKind: "Four of a kind"
        case .straightFlush: "Straight flush"
        }
    }
}

/// A complete five-card hand ranking. Equal values are true poker ties, regardless of suits.
/// Values can only be obtained from the evaluator, so impossible rankings cannot be constructed.
public struct HandValue: Hashable, Sendable, Comparable, CustomStringConvertible {
    // Category followed by five rank nibbles, with unused low nibbles zero-filled.
    let packed: UInt32

    init(packed: UInt32) { self.packed = packed }

    init(category: HandCategory, ranks: [Rank]) {
        var field: UInt32 = 0
        for rank in ranks { field = (field << HandEncoding.bitsPerRank) | UInt32(rank.rawValue) }
        field <<= (PokerRules.cardsPerHand - ranks.count) * HandEncoding.bitsPerRank
        self.init(packed: UInt32(category.rawValue) << HandEncoding.categoryShift | field)
    }

    /// The strongest category made by the holding.
    public var category: HandCategory {
        HandCategory(rawValue: Int(packed >> HandEncoding.categoryShift))!
    }

    /// Ranks in comparison order: made ranks first, then descending kickers.
    /// Two pair returns [higher pair, lower pair, kicker]; full house returns [trips, pair].
    /// Straights return only their high rank, with five representing the ace-low wheel.
    /// Flushes and high-card hands return all five ranks descending.
    public var tieBreakRanks: [Rank] {
        (0..<PokerRules.cardsPerHand).compactMap { position in
            let shift = (PokerRules.cardsPerHand - 1 - position) * HandEncoding.bitsPerRank
            return Rank(rawValue: Int((packed >> shift) & HandEncoding.rankMask))
        }
    }

    /// Compares category and every relevant kicker; suits never break ties.
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.packed < rhs.packed }

    /// Describes the category, made ranks, and all kickers in plain English.
    public func describe() -> String {
        let ranks = tieBreakRanks
        let first = ranks[0]
        func kickers(_ remaining: ArraySlice<Rank>) -> String {
            remaining.map(\.name).joined(separator: ", ") + (remaining.count == 1 ? " kicker" : " kickers")
        }
        switch category {
        case .highCard:
            return "High card, \(first.name), \(kickers(ranks.dropFirst()))"
        case .onePair:
            return "One pair, \(first.plural), \(kickers(ranks.dropFirst()))"
        case .twoPair:
            return
                "Two pair, \(first.plural) and \(ranks[1].plural), \(kickers(ranks.dropFirst(PokerRules.twoPairCount)))"
        case .threeOfAKind:
            return "Three of a kind, \(first.plural), \(kickers(ranks.dropFirst()))"
        case .straight, .straightFlush:
            return "\(category.description), \(first.name)-high"
        case .flush:
            return "Flush, \(first.name)-high, followed by \(ranks.dropFirst().map(\.name).joined(separator: ", "))"
        case .fullHouse:
            return "Full house, \(first.plural) full of \(ranks[1].plural)"
        case .fourOfAKind:
            return "Four of a kind, \(first.plural), \(kickers(ranks.dropFirst()))"
        }
    }

    /// The same complete plain-English description returned by describe().
    public var description: String { describe() }
}
