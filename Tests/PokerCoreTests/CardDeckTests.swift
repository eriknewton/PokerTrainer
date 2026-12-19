@testable import PokerCore
import Testing

func cards(_ text: String) throws -> [Card] {
    try text.split(separator: " ").map { try #require(Card(String($0))) }
}

@Test func cardNotationRoundTrips() throws {
    let deck = Deck()
    #expect(deck.count == PokerRules.cardsPerDeck)
    #expect(Set(deck.cards).count == PokerRules.cardsPerDeck)
    for card in deck.cards {
        #expect(Card(card.description) == card)
        #expect(Rank(card.rank.description) == card.rank)
        #expect(Suit(card.suit.description) == card.suit)
    }
    #expect(Card("As") == Card(rank: .ace, suit: .spades))
    #expect(Card("Td") == Card(rank: .ten, suit: .diamonds))
    #expect(Card("7h") == Card(rank: .seven, suit: .hearts))
    for invalid in ["", "A", "10s", "as", "AS", "1s", "Ax", " As", "As ", "🂡"] {
        #expect(Card(invalid) == nil)
    }
    #expect(Rank.two < Rank.ace)
}

@Test func reproducibleShuffleAndDeal() throws {
    var first = Deck()
    var same = Deck()
    var different = Deck()
    // Arbitrary reproducibility fixtures, not poker quantities.
    var source = SeededGenerator(seed: 42)
    var identicalSource = SeededGenerator(seed: 42)
    var otherSource = SeededGenerator(seed: 43)
    first.shuffle(using: &source)
    same.shuffle(using: &identicalSource)
    different.shuffle(using: &otherSource)
    #expect(first.cards == same.cards)
    #expect(first.cards != different.cards)
    #expect(Set(first.cards) == Set(Deck().cards))
    let original = first.cards
    #expect(first.deal() == original.last)
    #expect(first.count == PokerRules.cardsPerDeck - 1)
    let dealtHole = first.deal(PokerRules.holeCards)
    let hole = try #require(dealtHole)
    #expect(hole == Array(original.dropLast().suffix(PokerRules.holeCards).reversed()))
    #expect(first.count == PokerRules.cardsPerDeck - 1 - PokerRules.holeCards)
    let remaining = first.cards
    #expect(first.deal(first.count + 1) == nil)
    #expect(first.deal(-1) == nil)
    #expect(first.cards == remaining)
    #expect(first.deal(0) == [])
    #expect(first.deal(first.count) == Array(remaining.reversed()))
    #expect(first.count == 0)
    #expect(first.deal() == nil)
    #expect(first.deal(1) == nil)
    first.shuffle()
    #expect(first.count == 0)
    var systemDeck = Deck()
    systemDeck.shuffle()
    #expect(Set(systemDeck.cards) == Set(Deck().cards))
}

@Test func splitMixKnownSequence() {
    var source = SeededGenerator(seed: 0)
    // Published algorithm output for a zero seed, independent of Swift's shuffle implementation.
    #expect(source.next() == 0xE220_A839_7B1D_CDAF)
    #expect(source.next() == 0x6E78_9E6A_A1B9_65F4)
}
