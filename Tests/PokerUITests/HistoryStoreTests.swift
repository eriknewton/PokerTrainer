import Foundation
import PokerCore
@testable import PokerUI
import Testing

@MainActor @Test func historyRoundTripPreservesAllDisplayValues() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    #expect(FileManager.default.fileExists(atPath: directory.path))
    let hand = HistoryFixtures.record()
    store.append(hand)
    store.append(hand)
    #expect(store.notice == nil)
    #expect(store.records == [hand])
    let loaded = HistoryStore(directory: directory)
    #expect(loaded.records == [hand])
    #expect(loaded.records.first?.decisions == HistoryFixtures.decisions)
    let raw = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
    #expect(raw["version"] as? Int == HistoryStore.formatVersion)
    let decision = StoredDecision(PreviewData.review)
    #expect(decision.headline == PreviewData.review.grade.headline)
    #expect(decision.chanceToWin == PreviewData.review.grade.chanceToWin)
    #expect(decision.assumption == PreviewData.review.grade.assumption)
    #expect(decision.options.map(\.label) == PreviewData.review.grade.options.map(\.option.label))
    #expect(decision.options.map(\.tags) == PreviewData.review.grade.options.map(\.tags))
    #expect(decision.options.map(\.isPlayedAction) == PreviewData.review.grade.options.map(\.isPlayedAction))
}

@MainActor @Test func historyCapKeepsNewestDatesAcrossReload() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    let overflow = 5
    let total = HistoryStore.maximumHands + overflow
    // Insert newest first: an append-only prefix/suffix cap would keep the wrong hands.
    for index in (0..<total).reversed() {
        store.append(
            HistoryFixtures.record(
                number: index,
                date: HistoryFixtures.referenceDate.addingTimeInterval(Double(index)), decisions: []))
    }
    #expect(store.records.count == HistoryStore.maximumHands)
    #expect(store.records.map(\.handNumber) == Array((overflow..<total).reversed()))
    #expect(HistoryStore(directory: directory).records == store.records)
}

@MainActor @Test func historyUnreadableFileIsPreservedAndNoticeConsumedOnce() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent(HistoryStore.fileName)
    let original = Data("This is not a history file.".utf8)
    try original.write(to: file)
    let store = HistoryStore(directory: directory)
    #expect(store.records.isEmpty)
    #expect(store.notice != nil)
    #expect(store.takeNotice() != nil)
    #expect(store.takeNotice() == nil)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    let backup = try #require(
        FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
    #expect(backup.lastPathComponent.hasSuffix(".unreadable"))
    #expect(backup.lastPathComponent.contains(Date().ISO8601Format().prefix(10)))
    #expect(try Data(contentsOf: backup) == original)
    store.append(HistoryFixtures.record())
    #expect(HistoryStore(directory: directory).records == store.records)
    #expect(try Data(contentsOf: backup) == original)
}

@MainActor @Test func historyUnsupportedVersionIsPreserved() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let initial = HistoryStore(directory: directory)
    let futureVersion = HistoryStore.formatVersion + 1
    let original = try JSONSerialization.data(withJSONObject: ["version": futureVersion, "hands": []])
    try original.write(to: initial.fileURL)
    let loaded = HistoryStore(directory: directory)
    #expect(loaded.records.isEmpty && loaded.notice != nil)
    let backup = try #require(
        FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
    #expect(try Data(contentsOf: backup) == original)
}

@MainActor @Test func historyReadFailureProtectsOriginalFromWrites() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent(HistoryStore.fileName)
    // A directory at the file path cannot be read as JSON or silently replaced.
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
    let store = HistoryStore(directory: directory)
    store.append(HistoryFixtures.record())
    #expect(store.notice != nil)
    var isDirectory: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory))
    #expect(isDirectory.boolValue)
}

@MainActor @Test func historyClearDeletesRecordsAndFile() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    HistoryFixtures.records.forEach(store.append)
    store.clear()
    #expect(store.records.isEmpty && store.notice == nil)
    #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    #expect(HistoryStore(directory: directory).records.isEmpty)
    store.clear()
    #expect(store.notice == nil)
}

@Test func historySummaryUsesOnlyCostlyRulesWithStableTies() {
    var well = StoredDecision(PreviewData.review)
    well.verdict = .wellPlayed
    well.rule = .earlySeatStrongHands
    var reasonable = well
    reasonable.verdict = .reasonable
    var costly = StoredDecision(PreviewData.costlyReview)
    costly.rule = .betWhenWorseCalls
    var second = costly
    second.rule = .halfPotQuarter
    var third = costly
    third.rule = .earlySeatStrongHands
    let records = [
        HistoryFixtures.record(net: 46, decisions: [well, reasonable, costly, costly, second]),
        HistoryFixtures.record(net: -120, decisions: [well, costly, second, third]),
        HistoryFixtures.record(net: 0, decisions: []),
    ]
    let summary = HistorySummary(records: records)
    #expect(summary.handsPlayed == 3 && summary.netChips == -74)
    #expect(summary.wellPlayed == 2 && summary.reasonable == 1 && summary.costly == 6)
    #expect(summary.habits.map(\.habit) == CoachHabit.allCases)
    #expect(summary.habits.map(\.graded) == [4, 3, 2, 0, 0])
    #expect(summary.habits.map(\.sound) == [3, 0, 0, 0, 0])
    #expect(
        summary.habits.map(\.topCostlyRule) == [.earlySeatStrongHands, .betWhenWorseCalls, .halfPotQuarter, nil, nil])
    #expect(summary.focus == nil)  // Every habit is below the named minimum.
    #expect(summary.netLabel == "Down 74 chips")
    #expect(HistorySummary(records: []).netLabel == "Even")
    #expect(HistorySummary(records: [HistoryFixtures.record(net: 46)]).netLabel == "Up 46 chips")
    var tied = third
    tied.rule = .kickerTrouble
    let tie = HistorySummary(records: [HistoryFixtures.record(decisions: [tied, third])])
    #expect(tie.habits.first?.topCostlyRule == .earlySeatStrongHands)
    let sound = HistorySummary(records: [HistoryFixtures.record(decisions: [well, reasonable])])
    #expect(sound.habits.allSatisfy { $0.topCostlyRule == nil })
}

@Test func historyRowSpeaksCardsPositionChipsAndVerdicts() {
    let record = HistoryFixtures.record(decisions: [StoredDecision(PreviewData.costlyReview)])
    #expect(record.spokenLabel == "King of spades, Jack of spades, button, won 14 chips, one costly decision")
    #expect(HistoryFixtures.record(net: -6).netLabel == "Lost 6")
    #expect(HistoryFixtures.record(net: 0).netLabel == "Even")
}

@MainActor @Test func historyRecordsExactlyFiftyCompletedCoachedHandsAndExcludesTopUps() async throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    var settings = TableSettings()
    settings.coach = .everyDecision
    settings.timer = .off
    let stacks =
        [HistoryFixtures.initialShortStack]
        + Array(repeating: TableSettings().startingStack, count: TableRules.trainerSeats - 1)
    let session = try GameSession(
        settings: settings, seed: HistoryFixtures.seed, actionPause: 0, boardPause: 0,
        initialStacks: stacks, initialButton: HistoryFixtures.initialButton, historyStore: store)
    defer { session.stop() }
    var topUps = 0
    var random = SeededGenerator(seed: HistoryFixtures.actionSeed)
    var sawPreflopFold = false
    var sawNoShowdown = false
    for hand in 1...HistoryFixtures.simulationHands {
        if session.needsTopUp {
            let before = session.seats[TableSettings.humanSeat].stack
            session.topUp()
            topUps += session.seats[TableSettings.humanSeat].stack - before
        }
        await session.startHand()
        var decisions = 0
        while !session.isComplete {
            decisions += 1
            try #require(decisions < HistoryFixtures.decisionLimit)
            try #require(session.errorMessage == nil)
            let legal = try #require(session.humanLegalActions)
            var actions: [PlayerAction] = [.fold]
            if legal.canCheck { actions.append(.check) }
            if legal.callAmount != nil { actions.append(.call) }
            if let range = legal.betRange { actions.append(.bet(range.upperBound)) }
            if let range = legal.raiseRange { actions.append(.raise(to: range.upperBound)) }
            let action = try #require(actions.randomElement(using: &random))
            if session.board.isEmpty && action == .fold { sawPreflopFold = true }
            await session.act(action)
            if session.reviewPresented { await session.continueAfterReview() }
        }
        sawNoShowdown = sawNoShowdown || session.winningCards.isEmpty
        #expect(store.records.count == hand)
        let record = try #require(store.records.first { $0.handNumber == hand })
        #expect(record.netChips == session.handNetResult)
        #expect(record.cards == session.mostRecentStartingHand)
        #expect(record.board == session.board && record.result == session.result)
        #expect(record.position == session.seats[TableSettings.humanSeat].position)
        #expect(record.decisions == session.handReview.map(StoredDecision.init))
        await session.continueAfterReview()
        await session.continueAfterReview()
        #expect(store.records.count == hand)
    }
    #expect(topUps > 0)
    #expect(sawPreflopFold && sawNoShowdown)
    #expect(Set(store.records.map(\.id)).count == HistoryFixtures.simulationHands)
    #expect(Set(store.records.map(\.handNumber)).count == HistoryFixtures.simulationHands)
    #expect(
        store.records.reduce(0) { $0 + $1.netChips } == session.seats[TableSettings.humanSeat].stack
            - HistoryFixtures.initialShortStack - topUps)
    #expect(HistoryStore(directory: directory).records == store.records)
}

@MainActor @Test func historyDoesNotRecordAbandonedHand() async throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    var settings = TableSettings()
    settings.timer = .off
    settings.coach = .everyDecision
    let humanFirstButton = 3
    let session = try GameSession(
        settings: settings, seed: HistoryFixtures.seed, actionPause: 0, boardPause: 0,
        initialButton: humanFirstButton, historyStore: store)
    await session.startHand()
    try #require(!session.isComplete)
    await session.act(.call)
    try #require(!session.isComplete && !session.handReview.isEmpty)
    session.stop()
    await session.continueAfterReview()
    #expect(store.records.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
}

@MainActor @Test func historyCoachOnRequestStillRecordsDecisions() async throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    var settings = TableSettings()
    settings.coach = .off
    settings.timer = .off
    let session = try GameSession(
        settings: settings, seed: HistoryFixtures.seed, actionPause: 0, boardPause: 0, historyStore: store)
    defer { session.stop() }
    await session.startHand()
    var steps = 0
    while !session.isComplete {
        steps += 1
        try #require(steps < HistoryFixtures.decisionLimit)
        let legal = try #require(session.humanLegalActions)
        await session.act(legal.canCheck ? .check : .call)
    }
    #expect(store.records.count == 1)
    // On request the coach still grades every decision, so history keeps them.
    #expect(store.records.first?.decisions.isEmpty == false)
}

@MainActor @Test func historyRecordsHumanWinWithoutShowdownWithAfterHandCoach() async throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    var settings = TableSettings()
    settings.timer = .off
    settings.coach = .afterHand
    for index in settings.opponents.indices { settings.opponents[index].personality = .cautious }
    let humanFirstButton = 3
    let seedsToTry: ClosedRange<UInt64> = 1...100
    var found = false
    for seed in seedsToTry where !found {
        let session = try GameSession(
            settings: settings, seed: seed, actionPause: 0, boardPause: 0,
            initialButton: humanFirstButton, historyStore: store)
        await session.startHand()
        let raise = try #require(session.humanLegalActions?.raiseRange)
        await session.act(.raise(to: raise.upperBound))
        try #require(session.isComplete)
        if session.winningCards.isEmpty && session.handNetResult > 0 {
            let record = try #require(store.records.first)
            #expect(record.netChips == session.handNetResult)
            #expect(record.board.isEmpty)
            #expect(record.result == session.result)
            #expect(record.decisions == session.handReview.map(StoredDecision.init))
            #expect(record.result.contains("after everyone else folds"))
            let count = store.records.count
            await session.continueAfterReview()
            #expect(store.records.count == count)
            found = true
        }
        session.stop()
    }
    #expect(found)
}
