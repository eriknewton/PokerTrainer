import Foundation
import PokerCore
@testable import PokerUI

/// Authored history for persistence assertions and reviewer renders; never used by live play.
enum HistoryFixtures {
    static let dayCount = 3
    static let recordCount = 8
    static let simulationHands = 50
    static let decisionLimit = 100
    static let initialShortStack = 1
    static let initialButton = 4
    static let seed: UInt64 = 0xA1570
    static let actionSeed: UInt64 = 0xDEC1510
    static let referenceDate = Date(timeIntervalSince1970: 1_794_600_000)
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static var decisions: [StoredDecision] {
        var flop = StoredDecision(PreviewData.review)
        flop.id = 1
        var turn = StoredDecision(PreviewData.costlyReview)
        turn.id = 2
        turn.street = "Turn"
        turn.board = PreviewData.cards("Kd 8s 3c 2h")
        turn.context = "Marla checked to you. The pot was 25."
        var river = flop
        river.id = 3
        river.street = "River"
        river.board = PreviewData.cards("Kd 8s 3c 2h 9d")
        river.context = "Marla checked to you. The pot was 25."
        river.headline = "You bet 16"
        river.verdict = .reasonable
        river.baseline.title = "Bet 16 for value"
        river.adjustment.title = "Bet 16 for value"
        river.options = [
            .init(label: "Check", tags: [], isPlayedAction: false),
            .init(label: "Bet 16", tags: ["You played this", "Baseline"], isPlayedAction: true),
        ]
        return [flop, turn, river]
    }
    static func record(
        number: Int = 1, date: Date = referenceDate, net: Int = 14,
        decisions: [StoredDecision] = decisions
    ) -> HandRecord {
        HandRecord(
            date: date, handNumber: number, cards: PreviewData.cards("Ks Js"), position: .button,
            board: PreviewData.cards("Kd 8s 3c 2h 9d"), netChips: net,
            result: net > 0
                ? "You win 46 with a pair of kings."
                : net < 0 ? "Marla wins 25 with two pair, kings and nines." : "You and Marla split the pot.",
            opponents: TableSettings().opponents.map { .init(name: $0.name, style: $0.styleLabel) },
            decisions: decisions)
    }
    static var records: [HandRecord] {
        let results = [14, -6, 0, -20, 46, -8, 12, -4]
        return results.enumerated().map { index, net in
            let dayOffset = -(index % dayCount)
            let date = calendar.date(byAdding: .day, value: dayOffset, to: referenceDate)!
                .addingTimeInterval(-Double(index))
            return record(
                number: recordCount - index, date: date, net: net,
                decisions: index == results.count - 1 ? [] : decisions)
        }
    }
    static func rated(_ rule: CoachRule?, _ verdict: StoredVerdict, count: Int) -> [StoredDecision] {
        (0..<count).map { index in
            var decision = StoredDecision(PreviewData.review)
            decision.id = index
            decision.rule = rule
            decision.verdict = verdict
            return decision
        }
    }
    static var habitDecisions: [StoredDecision] {
        // One full minimum per habit, except position; folding has the lowest sound share.
        let minimum = HabitScore.minimumGradedDecisions
        return rated(.earlySeatStrongHands, .wellPlayed, count: minimum)
            + rated(.betWhenWorseCalls, .reasonable, count: minimum)
            + rated(.halfPotQuarter, .wellPlayed, count: minimum)
            + rated(.believeQuietBettors, .costly, count: minimum / 2)
            + rated(.onePairVersusRaise, .wellPlayed, count: minimum / 2)
            + rated(.positionIsPower, .wellPlayed, count: minimum - 1)
    }
    static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(
            "PokerHistoryTests-\(UUID().uuidString)", isDirectory: true)
    }
}
