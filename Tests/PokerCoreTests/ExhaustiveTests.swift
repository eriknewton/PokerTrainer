@testable import PokerCore
import Testing

@Test func exhaustiveFiveCardCategoryFrequencies() throws {
    // Standard five-card frequencies; straight flush includes the four royal flushes.
    let expected: [HandCategory: Int] = [
        .straightFlush: 40, .fourOfAKind: 624, .fullHouse: 3_744,
        .flush: 5_108, .straight: 10_200, .threeOfAKind: 54_912,
        .twoPair: 123_552, .onePair: 1_098_240, .highCard: 1_302_540,
    ]
    let totalFiveCardHands = 2_598_960  // C(52, 5).
    let deck = Deck().cards
    var hand = Array(deck.prefix(PokerRules.cardsPerHand))
    var counts = Array(repeating: 0, count: HandCategory.allCases.count)
    let clock = ContinuousClock()
    let started = clock.now
    // Positional offsets are derived from the five-card subset size.
    let last = PokerRules.cardsPerHand - 1
    let fourth = last - 1
    let third = fourth - 1
    let second = third - 1
    for a in 0..<(deck.count - last) {
        hand[0] = deck[a]
        for b in (a + 1)..<(deck.count - fourth) {
            hand[second] = deck[b]
            for c in (b + 1)..<(deck.count - third) {
                hand[third] = deck[c]
                for d in (c + 1)..<(deck.count - second) {
                    hand[fourth] = deck[d]
                    for e in (d + 1)..<deck.count {
                        hand[last] = deck[e]
                        counts[try HandEvaluator.evaluate(hand).category.rawValue] += 1
                    }
                }
            }
        }
    }
    let elapsed = started.duration(to: clock.now)
    #expect(counts.reduce(0, +) == totalFiveCardHands)
    for category in HandCategory.allCases { #expect(counts[category.rawValue] == expected[category]) }
    print("EXHAUSTIVE: \(totalFiveCardHands) hands in \(elapsed); counts=\(counts)")
}

@Test func seededSevenCardReferenceCrossCheck() throws {
    let sampleCount = 5_000  // Statistical cross-check budget, independent of the game rules.
    var generator = SeededGenerator(seed: 0xC0FFEE)
    for _ in 0..<sampleCount {
        var deck = Deck()
        deck.shuffle(using: &generator)
        let dealt = deck.deal(PokerRules.maximumEvaluatedCards)
        let hand = try #require(dealt)
        let fast = try HandEvaluator.evaluate(hand)
        let reference = referenceBest(hand)
        #expect(fast == reference, "Holding: \(hand)")
        let selected = try HandEvaluator.evaluateWithCards(hand)
        #expect(selected.value == fast)
        #expect(referenceFive(selected.cards) == fast)
    }
}
