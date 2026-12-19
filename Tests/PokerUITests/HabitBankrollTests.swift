import Foundation
import PokerCore
@testable import PokerUI
import Testing

@Test func habitMinimumLegacyAndAllSoundStates() throws {
    let minimum = HabitScore.minimumGradedDecisions
    let legacy = HistoryFixtures.rated(nil, .costly, count: minimum)
    let below = HistorySummary(records: [
        HistoryFixtures.record(
            decisions:
                HistoryFixtures.rated(.believeQuietBettors, .costly, count: minimum - 1) + legacy)
    ])
    #expect(below.habits.map(\.graded).reduce(0, +) == minimum - 1)
    #expect(below.habits.allSatisfy { $0.countLabel == "Not enough hands yet" })
    #expect(below.focus == nil && !below.hasEnoughDecisions)
    #expect(below.habitMessage == "Play more hands with the coach on to see your habits.")
    let empty = HistorySummary(records: [])
    #expect(empty.habits.count == CoachHabit.allCases.count && empty.focus == nil)
    #expect(empty.habits.allSatisfy { $0.graded == 0 && $0.sound == 0 && $0.topCostlyRule == nil })
    let sound = HistorySummary(records: [
        HistoryFixtures.record(
            decisions:
                HistoryFixtures.rated(.halfPotQuarter, .wellPlayed, count: minimum / 2)
                + HistoryFixtures.rated(.twoAndFour, .reasonable, count: minimum / 2) + legacy)
    ])
    let price = try #require(sound.habits.first { $0.habit == .priceToCall })
    #expect(price.graded == minimum && price.sound == minimum && price.topCostlyRule == nil)
    #expect(price.countLabel == "8 of 8" && price.soundShare == 1)
    #expect(price.spokenLabel == "Price to call, 8 of 8 decisions sound")
    #expect(sound.hasEnoughDecisions && sound.focus == nil)
    #expect(sound.habitMessage == "Nothing costly in these hands.")
}

@Test func habitFocusUsesShareThenCostlyCountThenDeclaredOrder() throws {
    let minimum = HabitScore.minimumGradedDecisions
    let half = minimum / 2
    let starting =
        HistoryFixtures.rated(.earlySeatStrongHands, .costly, count: half)
        + HistoryFixtures.rated(.raiseOrFold, .wellPlayed, count: half)
    let value =
        HistoryFixtures.rated(.betWhenWorseCalls, .costly, count: half)
        + HistoryFixtures.rated(.bigAgainstCallers, .reasonable, count: half)
    func summary(_ decisions: [StoredDecision]) -> HistorySummary {
        HistorySummary(records: [HistoryFixtures.record(decisions: decisions)])
    }
    #expect(summary(value + starting).focus?.habit == .startingHands)
    #expect(summary(starting + value + value).focus?.habit == .bettingForValue)
    let lowerShare = HistoryFixtures.rated(.halfPotQuarter, .costly, count: minimum)
    #expect(summary(starting + value + value + lowerShare).focus?.habit == .priceToCall)
    let authored = summary(HistoryFixtures.habitDecisions)
    #expect(authored.focus?.habit == .foldingWhenBeaten)
    #expect(authored.focus?.topCostlyRule == .believeQuietBettors)
    #expect(authored.habitMessage == "Work on: Folding when beaten")
    // A frequent sound rule must never displace a costly rule, even when encountered first.
    let rules = summary(
        HistoryFixtures.rated(.earlySeatStrongHands, .wellPlayed, count: minimum)
            + HistoryFixtures.rated(.callingARaise, .costly, count: half)
            + HistoryFixtures.rated(.kickerTrouble, .costly, count: half))
    #expect(rules.habits.first?.topCostlyRule == .kickerTrouble)
    let counts = summary(
        HistoryFixtures.rated(.believeQuietBettors, .wellPlayed, count: 14)
            + HistoryFixtures.rated(.onePairVersusRaise, .costly, count: 3))  // Authored 14-of-17 example.
    #expect(counts.focus?.spokenLabel == "Folding when beaten, 14 of 17 decisions sound")
}

@MainActor @Test func lifetimeTotalSurvivesCapDuplicatesReloadAndClear() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    let handNet = TableSettings.bigBlind
    let overflow = 5
    let total = HistoryStore.maximumHands + overflow
    let oldest = HistoryFixtures.record(number: 0, net: handNet, decisions: [])
    store.append(oldest)
    for index in 1..<total {
        store.append(
            HistoryFixtures.record(
                number: index,
                date: HistoryFixtures.referenceDate.addingTimeInterval(Double(index)), net: handNet, decisions: []))
    }
    #expect(!store.records.contains { $0.id == oldest.id })
    store.append(oldest)  // Still remembered after eviction in this run.
    let latest = try #require(store.records.first)
    store.append(latest)
    #expect(store.records.count == HistoryStore.maximumHands)
    #expect(store.lifetimeNetChips == total * handNet)
    let loaded = HistoryStore(directory: directory)
    loaded.append(latest)
    #expect(loaded.lifetimeNetChips == total * handNet)
    #expect(loaded.records == store.records)
    loaded.clear()
    #expect(loaded.lifetimeNetChips == 0 && Bankroll(lifetimeNetChips: loaded.lifetimeNetChips) == Bankroll())
    #expect(HistoryStore(directory: directory).lifetimeNetChips == 0)
    loaded.append(latest)  // Clearing also resets identity tracking.
    #expect(loaded.lifetimeNetChips == handNet)
}

@MainActor @Test func oldArchiveStartsLifetimeTotalFromAllLoadedHands() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let initial = HistoryStore(directory: directory)
    let total = HistoryStore.maximumHands + 1
    let hands = (0..<total).map { HistoryFixtures.record(number: $0, net: -TableSettings.bigBlind, decisions: []) }
    let jsonHands = try JSONSerialization.jsonObject(with: JSONEncoder().encode(hands))
    let old = try JSONSerialization.data(withJSONObject: ["version": HistoryStore.formatVersion, "hands": jsonHands])
    try old.write(to: initial.fileURL)
    let loaded = HistoryStore(directory: directory)
    #expect(loaded.notice == nil && loaded.records.count == HistoryStore.maximumHands)
    #expect(loaded.lifetimeNetChips == -total * TableSettings.bigBlind)
    loaded.append(HistoryFixtures.record(net: TableSettings.bigBlind, decisions: []))
    #expect(HistoryStore(directory: directory).lifetimeNetChips == loaded.lifetimeNetChips)
}

@Test func bankrollStartsAtThirtyStandardBuyIns() {
    #expect(Bankroll.startingChips == 6_000)
    #expect(Bankroll().chips == Bankroll.startingChips)
    #expect(Bankroll().buyIns(at: .standard) == Bankroll.startingBuyIns)
    #expect(Bankroll(lifetimeNetChips: -Bankroll.startingChips - 1).chips == 0)
}

@Test(arguments: BuyIn.allCases) func bankrollBoundaries(_ buyIn: BuyIn) {
    let comfortableChips = Bankroll.comfortableBuyIns * buyIn.rawValue * TableSettings.bigBlind
    let comfortable = Bankroll(lifetimeNetChips: comfortableChips - Bankroll.startingChips)
    #expect(comfortable.buyIns(at: buyIn) == Bankroll.comfortableBuyIns)
    #expect(comfortable.status(at: buyIn) == .comfortable)
    let thin = Bankroll(lifetimeNetChips: comfortableChips - Bankroll.startingChips - 1)
    #expect(thin.buyIns(at: buyIn) == Bankroll.comfortableBuyIns - 1 && thin.status(at: buyIn) == .thin)
    let oneChip = Bankroll(lifetimeNetChips: 1 - Bankroll.startingChips)
    #expect(oneChip.buyIns(at: buyIn) == 0 && oneChip.status(at: buyIn) == .thin)
    let empty = Bankroll(lifetimeNetChips: -Bankroll.startingChips)
    #expect(empty.buyIns(at: buyIn) == 0 && empty.status(at: buyIn) == .empty)
}

@Test func bankrollSetupSentences() {
    let wonChips = 240
    let thinChips = 1_400
    #expect(
        Bankroll(lifetimeNetChips: wonChips).setupSentence(at: .standard)
            == "Bankroll 6,240 chips: 31 buy-ins at this size.")
    let thin = Bankroll(lifetimeNetChips: thinChips - Bankroll.startingChips)
    #expect(
        thin.setupSentence(at: .standard)
            == "Bankroll 1,400 chips: 7 buy-ins at this size. The usual rule is 20 or more, so a smaller buy-in fits better."
    )
    #expect(
        thin.setupSentence(at: .short) == "Bankroll 1,400 chips: 17 buy-ins at this size. The usual rule is 20 or more."
    )
    #expect(
        Bankroll(lifetimeNetChips: -Bankroll.startingChips).setupSentence(at: .standard)
            == "Your bankroll has run out. In a real game this is where you stop. Clearing history starts a new one.")
    #expect(Bankroll.resetSentence == "Your bankroll starts again at 6,000 chips.")
}

@Test func habitBankrollAndBreakCopyUsesPlainEnglish() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    // Scan string literals in every production file touched by this job, including accessibility copy.
    let files = [
        "HandRecord", "HistoryStore", "HistoryView", "Bankroll", "SetupView", "PokerRootView", "GameSession",
        "TableView", "LearnView",
    ]
    let literals = try NSRegularExpression(pattern: #""(?:\\.|[^"\\])*""#)
    let forbidden = #"\b(solver|optimal|GTO|equity|pot odds|outs|range|EV|dominated|tilt|BRM)\b"#
    for file in files {
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/PokerUI/\(file).swift"), encoding: .utf8)
        // Comments are not app copy; remove full-line comments before reading literals.
        let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        for match in literals.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
            let text = String(code[try #require(Range(match.range, in: code))])
            #expect(
                text.range(of: forbidden, options: [.regularExpression, .caseInsensitive]) == nil, "\(file): \(text)")
        }
    }
}
