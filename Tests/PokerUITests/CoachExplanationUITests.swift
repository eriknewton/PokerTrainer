import Foundation
import PokerCore
@testable import PokerUI
import Testing

// Literal pre-job-10 JSON: absence of the new keys is part of the fixture.
private let oldHandJSON = #"""
    {
      "id":"00000000-0000-0000-0000-000000000010", "date":0, "handNumber":10,
      "cards":[{"rank":13,"suit":3},{"rank":7,"suit":1}], "position":"Under the gun",
      "board":[], "netChips":0, "result":"You folded.", "opponents":[],
      "decisions":[{
        "id":1, "street":"Before the flop", "cards":[{"rank":13,"suit":3},{"rank":7,"suit":1}],
        "board":[], "context":"The pot was 3.", "headline":"You folded", "verdict":"Well played",
        "strength":"You have king and seven, of different suits.",
        "baseline":{"title":"Fold","reason":"Save your chips."}, "opponentName":"Otis",
        "adjustment":{"title":"Fold","reason":"Save your chips."}, "options":[],
        "lesson":"Choose strong starting hands.", "assumption":""
      }]
    }
    """#

@Test func oldFormatHandRecordLoadsWithoutNewPanels() throws {
    let hand = try JSONDecoder().decode(HandRecord.self, from: Data(oldHandJSON.utf8))
    let decision = try #require(hand.decisions.first)
    #expect(
        decision.why == nil && decision.whatWouldChangeIt == nil && decision.rule == nil
            && decision.repeatsBaseline == nil)
    #expect(decision.baseline.reason == "Save your chips.")
    #expect(try JSONDecoder().decode(HandRecord.self, from: JSONEncoder().encode(hand)) == hand)
}

@Test func newCoachFieldsPersistAndLegacyChanceIsBounded() throws {
    let original = StoredDecision(PreviewData.review)
    let restored = try JSONDecoder().decode(StoredDecision.self, from: JSONEncoder().encode(original))
    #expect(restored.why == PreviewData.review.grade.why)
    #expect(restored.rule == PreviewData.review.grade.rule)
    #expect(restored.repeatsBaseline == PreviewData.review.grade.repeatsBaseline)
    var old = original
    old.chanceToWin = 0
    #expect(
        old.chanceSafe("Your chance to win is 0%, against the hands Otis usually plays.")
            == "Your chance to win is under 5%, against the hands Otis usually plays.")
    old.chanceToWin = 1
    #expect(old.chanceSafe("Your hand wins about 100% of the time.") == "Your hand wins over 95% of the time.")
}

@Test func chartUsesNamedRaiseAndSentenceCase() throws {
    let cards = [Card("As")!, Card("8d")!]
    let fallback = TableChartModel(position: .bigBlind, cards: cards)
    #expect(fallback.assumedOpener == .button)
    #expect(fallback.summary == "You are in the big blind with ace eight offsuit (two different suits).")
    let early = TableChartModel(position: .bigBlind, cards: cards, opener: .underTheGun)
    #expect(early.assumedOpener == .underTheGun)
    let hand = try #require(fallback.markedHand)
    #expect(StandardRanges.calling(from: .bigBlind, against: fallback.assumedOpener)[hand] == 1)
    #expect(StandardRanges.calling(from: .bigBlind, against: early.assumedOpener)[hand] == 0)
    #expect(StandardRanges.reraising(against: early.assumedOpener)[HandClass("AA")!] == 1)
}

@Test func ruleSummaryCoversEveryHabitAndSkipsLegacyDecisions() {
    var decision = StoredDecision(PreviewData.costlyReview)
    decision.rule = nil
    #expect(
        HistorySummary(records: [HistoryFixtures.record(decisions: [decision])]).habits.allSatisfy {
            $0.graded == 0 && $0.topCostlyRule == nil
        })
    let decisions = CoachRule.allCases.map { rule in
        var copy = decision
        copy.rule = rule
        return copy
    }
    #expect(
        HistorySummary(records: [HistoryFixtures.record(decisions: decisions)]).habits.filter {
            $0.topCostlyRule != nil
        }.count == CoachHabit.allCases.count)
}
