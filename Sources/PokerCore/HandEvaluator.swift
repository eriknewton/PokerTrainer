/// Invalid input to a hand evaluation.
public enum HandEvaluationError: Error, Equatable, Sendable {
    /// The input did not contain five, six, or seven cards.
    case invalidCardCount(Int)
    /// A physical card appeared more than once.
    case duplicateCard(Card)
}

/// A ranked hand together with the five physical cards that make it.
public struct EvaluatedHand: Hashable, Sendable {
    /// The complete comparable ranking.
    public let value: HandValue
    /// Five input cards, ordered by made ranks then kickers (wheel ace last).
    /// Equivalent choices use suit declaration order: clubs, diamonds, hearts, spades.
    /// This deterministic display order gives suits no poker strength.
    public let cards: [Card]
}

/// Evaluates standard high poker directly from rank and suit bitmasks, without subset enumeration.
/// There is no shared mutable state; evaluations can safely run concurrently.
public enum HandEvaluator {
    /// Returns the best five-card value from five, six, or seven distinct cards.
    /// Throws HandEvaluationError for an invalid count or a repeated physical card.
    /// This hot path allocates no temporary arrays and does not sort the input.
    public static func evaluate(_ cards: [Card]) throws -> HandValue {
        guard (PokerRules.cardsPerHand...PokerRules.maximumEvaluatedCards).contains(cards.count) else {
            throw HandEvaluationError.invalidCardCount(cards.count)
        }
        return evaluate(try HandMasks(cards))
    }

    /// Zero-allocation evaluation from precomputed distinct card masks (used by EquityCalculator).
    @inline(__always)
    static func evaluate(_ masks: HandMasks) -> HandValue {
        let flush = masks.flush

        if flush != 0, let high = straightHigh(flush) {
            return value(.straightFlush, prefix: UInt32(high), prefixCount: 1)
        }
        if masks.quads != 0 {
            let rank = highestRank(masks.quads)
            return value(
                .fourOfAKind, prefix: UInt32(rank), prefixCount: 1,
                kickers: masks.ranks & ~bit(for: rank), kickerCount: 1)
        }
        if masks.trips != 0 {
            let rank = highestRank(masks.trips)
            let otherPairs = masks.pairs & ~bit(for: rank)
            if otherPairs != 0 {
                return value(
                    .fullHouse, prefix: UInt32(rank), prefixCount: 1,
                    kickers: otherPairs, kickerCount: 1)
            }
        }
        if flush != 0 { return value(.flush, kickers: flush, kickerCount: PokerRules.cardsPerHand) }
        if let high = straightHigh(masks.ranks) { return value(.straight, prefix: UInt32(high), prefixCount: 1) }
        if masks.trips != 0 {
            let rank = highestRank(masks.trips)
            return value(
                .threeOfAKind, prefix: UInt32(rank), prefixCount: 1,
                kickers: masks.ranks & ~bit(for: rank),
                kickerCount: PokerRules.cardsPerHand - PokerRules.tripsSize)
        }
        if masks.pairs.nonzeroBitCount >= PokerRules.twoPairCount {
            let high = highestRank(masks.pairs)
            let low = highestRank(masks.pairs & ~bit(for: high))
            let prefix = UInt32(high) << HandEncoding.bitsPerRank | UInt32(low)
            return value(
                .twoPair, prefix: prefix, prefixCount: PokerRules.twoPairCount,
                kickers: masks.ranks & ~(bit(for: high) | bit(for: low)),
                kickerCount: PokerRules.cardsPerHand - PokerRules.twoPairCount * PokerRules.pairSize)
        }
        if masks.pairs != 0 {
            let rank = highestRank(masks.pairs)
            return value(
                .onePair, prefix: UInt32(rank), prefixCount: 1,
                kickers: masks.ranks & ~bit(for: rank),
                kickerCount: PokerRules.cardsPerHand - PokerRules.pairSize)
        }
        return value(.highCard, kickers: masks.ranks, kickerCount: PokerRules.cardsPerHand)
    }

    /// Returns the value and one deterministic best set of five input cards.
    /// Use evaluate(_:) alone in simulations to avoid the display-selection work here.
    /// Throws the same validation errors as evaluate(_:).
    public static func evaluateWithCards(_ cards: [Card]) throws -> EvaluatedHand {
        let result = try evaluate(cards)
        let ranks = result.tieBreakRanks
        var pool = cards.sorted {
            $0.rank == $1.rank ? $0.suit.rawValue < $1.suit.rawValue : $0.rank > $1.rank
        }
        if result.category == .flush || result.category == .straightFlush {
            let suit = Suit.allCases.first { suit in
                cards.count(where: { $0.suit == suit }) >= PokerRules.cardsPerHand
            }!
            pool.removeAll { $0.suit != suit }
        }
        let wanted: [Rank]
        switch result.category {
        case .straight, .straightFlush:
            wanted = (0..<PokerRules.cardsPerHand).map { offset in
                let raw = ranks[0].rawValue - offset
                return raw < Rank.two.rawValue ? .ace : Rank(rawValue: raw)!
            }
        case .fourOfAKind:
            wanted = Array(repeating: ranks[0], count: PokerRules.quadsSize) + ranks.dropFirst()
        case .fullHouse:
            wanted =
                Array(repeating: ranks[0], count: PokerRules.tripsSize)
                + Array(repeating: ranks[1], count: PokerRules.pairSize)
        case .threeOfAKind:
            wanted = Array(repeating: ranks[0], count: PokerRules.tripsSize) + ranks.dropFirst()
        case .twoPair:
            wanted =
                ranks.prefix(PokerRules.twoPairCount).flatMap { Array(repeating: $0, count: PokerRules.pairSize) }
                + ranks.dropFirst(PokerRules.twoPairCount)
        case .onePair:
            wanted = Array(repeating: ranks[0], count: PokerRules.pairSize) + ranks.dropFirst()
        case .flush, .highCard:
            wanted = ranks
        }
        let selected = wanted.map { rank in pool.remove(at: pool.firstIndex(where: { $0.rank == rank })!) }
        return EvaluatedHand(value: result, cards: selected)
    }

    private static func bit(for rank: Int) -> UInt16 { 1 << (rank - Rank.two.rawValue) }

    private static func highestRank(_ mask: UInt16) -> Int {
        UInt16.bitWidth - 1 - mask.leadingZeroBitCount + Rank.two.rawValue
    }

    private static func straightHigh(_ mask: UInt16) -> Int? {
        var starts = mask
        for offset in 1..<PokerRules.cardsPerHand { starts &= mask >> offset }
        if starts != 0 { return highestRank(starts) + PokerRules.cardsPerHand - 1 }
        return mask & HandEncoding.wheelMask == HandEncoding.wheelMask ? HandEncoding.wheelHigh : nil
    }

    private static func value(
        _ category: HandCategory, prefix: UInt32 = 0, prefixCount: Int = 0,
        kickers: UInt16 = 0, kickerCount: Int = 0
    ) -> HandValue {
        var field = prefix
        var remaining = kickers
        for _ in 0..<kickerCount {
            let rank = highestRank(remaining)
            field = field << HandEncoding.bitsPerRank | UInt32(rank)
            remaining &= ~bit(for: rank)
        }
        let padding = PokerRules.cardsPerHand - prefixCount - kickerCount
        field <<= padding * HandEncoding.bitsPerRank
        return HandValue(packed: UInt32(category.rawValue) << HandEncoding.categoryShift | field)
    }

    /// Fixed-size masks keep the evaluator's hot path free of sorting and temporary arrays.
    struct HandMasks {
        var ranks: UInt16 = 0
        var pairs: UInt16 = 0
        var trips: UInt16 = 0
        var quads: UInt16 = 0
        var clubs: UInt16 = 0
        var diamonds: UInt16 = 0
        var hearts: UInt16 = 0
        var spades: UInt16 = 0

        init() {}

        init(_ cards: [Card]) throws {
            var seen: UInt64 = 0
            for card in cards {
                let identity = card.identityBit
                guard seen & identity == 0 else { throw HandEvaluationError.duplicateCard(card) }
                seen |= identity
                add(card)
            }
        }

        @inline(__always)
        mutating func add(_ card: Card) {
            let bit = card.rank.bit
            quads |= trips & bit
            trips |= pairs & bit
            pairs |= ranks & bit
            ranks |= bit
            switch card.suit {
            case .clubs: clubs |= bit
            case .diamonds: diamonds |= bit
            case .hearts: hearts |= bit
            case .spades: spades |= bit
            }
        }

        var flush: UInt16 {
            // At most one suit can have five cards in a holding of at most seven.
            if clubs.nonzeroBitCount >= PokerRules.cardsPerHand {
                return clubs
            } else if diamonds.nonzeroBitCount >= PokerRules.cardsPerHand {
                return diamonds
            } else if hearts.nonzeroBitCount >= PokerRules.cardsPerHand {
                return hearts
            } else if spades.nonzeroBitCount >= PokerRules.cardsPerHand {
                return spades
            } else {
                return 0
            }

        }
    }
}
