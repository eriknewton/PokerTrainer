@testable import PokerCore

// Intentionally slow and independent: sort groups, test consecutive ranks, enumerate subsets.
// No production bitmask helpers are used here.
func referenceFive(_ cards: [Card]) -> HandValue {
    precondition(cards.count == PokerRules.cardsPerHand)
    let ranks = cards.map(\.rank).sorted(by: >)
    let groups = Dictionary(grouping: ranks, by: { $0 }).map { (rank: $0.key, count: $0.value.count) }
        .sorted { $0.count == $1.count ? $0.rank > $1.rank : $0.count > $1.count }
    let flush = cards.allSatisfy { $0.suit == cards[0].suit }
    let unique = Array(Set(ranks)).sorted(by: >)
    var straight: Rank?
    if unique.count == PokerRules.cardsPerHand {
        if unique == [.ace, .five, .four, .three, .two] {
            straight = .five
        } else if zip(unique, unique.dropFirst()).allSatisfy({ $0.rawValue == $1.rawValue + 1 }) {
            straight = unique[0]
        }
    }
    if flush, let straight { return HandValue(category: .straightFlush, ranks: [straight]) }
    if groups[0].count == PokerRules.quadsSize {
        return HandValue(category: .fourOfAKind, ranks: groups.map(\.rank))
    }
    if groups[0].count == PokerRules.tripsSize && groups[1].count == PokerRules.pairSize {
        return HandValue(category: .fullHouse, ranks: groups.map(\.rank))
    }
    if flush { return HandValue(category: .flush, ranks: ranks) }
    if let straight { return HandValue(category: .straight, ranks: [straight]) }
    if groups[0].count == PokerRules.tripsSize {
        return HandValue(category: .threeOfAKind, ranks: groups.map(\.rank))
    }
    if groups.filter({ $0.count == PokerRules.pairSize }).count == PokerRules.twoPairCount {
        return HandValue(category: .twoPair, ranks: groups.map(\.rank))
    }
    if groups[0].count == PokerRules.pairSize {
        return HandValue(category: .onePair, ranks: groups.map(\.rank))
    }
    return HandValue(category: .highCard, ranks: ranks)
}

func referenceBest(_ cards: [Card]) -> HandValue {
    var best: HandValue?
    // Removing every pair of positions from seven cards enumerates C(7, 2) = 21 subsets.
    precondition(cards.count == PokerRules.maximumEvaluatedCards)
    for first in cards.indices {
        for second in (first + 1)..<cards.count {
            let subset = cards.enumerated().filter { $0.offset != first && $0.offset != second }.map(\.element)
            let candidate = referenceFive(subset)
            if best == nil || candidate > best! { best = candidate }
        }
    }
    return best!
}
