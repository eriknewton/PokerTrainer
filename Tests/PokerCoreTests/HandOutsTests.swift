@testable import PokerCore
import Testing

private func outsCards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }

@Test func aFlushDrawWithTwoHighCardsCountsBothKindsOfOuts() throws {
    let outs = try #require(HandOuts.count(hero: outsCards("Ah Kh"), board: outsCards("Qh 7h 2c")))
    #expect(outs.groups.map(\.name) == ["Flush", "Top pair"])
    #expect(outs.groups.map { $0.cards.count } == [9, 6])
    #expect(outs.outs == 15)
    #expect(outs.summary == "Flush 9 · Top pair 6")
    #expect(outs.groups[0].which == "any heart")
    #expect(outs.groups[1].which == "an ace or a king")
    #expect(ChanceWording.percent(outs.nextCard) == "32%")
    #expect(outs.byRiver.map(ChanceWording.percent) == "54%")
}

@Test func anOpenEndedStraightDrawHasEightOuts() throws {
    let outs = try #require(HandOuts.count(hero: outsCards("8h 9h"), board: outsCards("6c 7d Ks")))
    #expect(outs.summary == "Straight 8")
    #expect(outs.groups[0].which == "a ten or a five")
    #expect(ChanceWording.percent(outs.nextCard) == "17%")
    #expect(outs.byRiver.map(ChanceWording.percent) == "31%")
}

@Test func aSetOnTheTurnCountsFullHousesAndFourOfAKind() throws {
    let outs = try #require(HandOuts.count(hero: outsCards("7c 7d"), board: outsCards("7h Ks 2c 9d")))
    #expect(outs.summary == "Four of a kind 1 · Full house 9")
    #expect(outs.cardsToCome == 1)
    #expect(outs.byRiver == nil)
    #expect(outs.unseen == 46)
}

@Test func cardsThatImproveOnlyTheBoardAreNotOuts() throws {
    // A king fills the board's own full house; a two or three leaves the board's two pair on top.
    let outs = try #require(HandOuts.count(hero: outsCards("2c 3d"), board: outsCards("Ah Ad Kh Ks")))
    #expect(outs.outs == 0)
    // Pairing the board's queen is everyone's pair, not yours.
    let flush = try #require(HandOuts.count(hero: outsCards("Ah Kh"), board: outsCards("Qh 7h 2c")))
    #expect(flush.groups.allSatisfy { group in !group.cards.contains { $0.rank == .queen && $0.suit != .hearts } })
}

@Test func noOutsBeforeTheFlopOrOnTheRiver() {
    #expect(HandOuts.count(hero: outsCards("Ah Kh"), board: []) == nil)
    #expect(HandOuts.count(hero: outsCards("Ah Kh"), board: outsCards("Qh 7h 2c 3d 4s")) == nil)
}

@Test func straightFlushOutsIncludeSuitAndUnderpairsOnPairedBoardAreNotTwoPairOuts() throws {
    let sf = try #require(HandOuts.count(hero: outsCards("Jh Th"), board: outsCards("9h 8h 2c")))
    let sfGroup = try #require(sf.groups.first { $0.category == .straightFlush })
    #expect(sfGroup.which.contains("heart"))
    // Under-cards 7c 6d on a paired Q-Q-2 board should not claim 6 two-pair outs.
    let paired = try #require(HandOuts.count(hero: outsCards("7c 6d"), board: outsCards("Qh Qd 2s")))
    #expect(paired.groups.allSatisfy { $0.category != .twoPair })
}
