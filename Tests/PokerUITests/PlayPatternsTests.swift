import Foundation
import PokerCore
@testable import PokerUI
import Testing

/// Authored ledger hands for pattern counts; every field not under test is fixed.
private enum LedgerFixtures {
    static let start = Date(timeIntervalSince1970: 1_794_600_000)
    static func hand(
        _ index: Int, position: Position = .button, net: Int = 0, pot: Int = 10, winners: [Int] = [0],
        table: TableKind? = .strongest, actions: [LedgerHand.Action]? = nil, grades: [LedgerHand.Grade] = [],
        showdown: Bool = false
    ) -> LedgerHand {
        LedgerHand(
            date: start.addingTimeInterval(Double(index)), table: table?.rawValue, startingStack: 200,
            position: position, cards: PreviewData.cards("Ks Js"), board: [], netChips: net, pot: pot,
            showdown: showdown, winners: winners,
            opponents: TableSettings().opponents.map { .init(seat: $0.id, name: $0.name, style: $0.styleLabel) },
            actions: actions, grades: grades)
    }
    static func act(_ seat: Int, _ kind: LedgerHand.Action.Kind, paid: Int = 0) -> LedgerHand.Action {
        .init(seat: seat, street: .preflop, kind: kind, paid: paid)
    }
}

@Test func actsAfterFollowsTheOrderAfterTheFlop() {
    // You first to act before the flop: the player two seats on (cutoff) acts after you.
    #expect(PlayPatterns.actsAfter(seat: 2, you: .underTheGun))
    // You on the button: everyone acts before you.
    #expect((1..<TableRules.trainerSeats).allSatisfy { !PlayPatterns.actsAfter(seat: $0, you: .button) })
    // You in the small blind: everyone acts after you.
    #expect((1..<TableRules.trainerSeats).allSatisfy { PlayPatterns.actsAfter(seat: $0, you: .smallBlind) })
    // You in the cutoff: only the button (next seat) acts after you.
    #expect(PlayPatterns.actsAfter(seat: 1, you: .cutoff))
    #expect(!PlayPatterns.actsAfter(seat: 2, you: .cutoff))
}

@Test func patternsSplitPotsSeatsAndBigLossesByWhoActsAfter() {
    let big = PlayPatterns.bigPotChips
    let hands = [
        LedgerFixtures.hand(0, position: .underTheGun, net: -300, pot: big * 3, winners: [2]),  // cutoff, after you
        LedgerFixtures.hand(1, position: .button, net: -150, pot: big * 2, winners: [3]),  // before you
        LedgerFixtures.hand(2, position: .button, net: 40, pot: big, winners: [0]),
        LedgerFixtures.hand(3, position: .bigBlind, net: -2, pot: 5, winners: [4]),
        LedgerFixtures.hand(4, position: .cutoff, net: 3, pot: 3, winners: [0]),
        LedgerFixtures.hand(5, position: .cutoff, net: 99, pot: 200, winners: [0], table: .mixed),
    ]
    let patterns = PlayPatterns(ledger: hands.shuffled(), table: .strongest)
    #expect(patterns.hands == 5 && patterns.net == -409)
    #expect(patterns.bigPots == .init(count: 3, net: -410))
    #expect(patterns.smallPots == .init(count: 2, net: 1))
    #expect(patterns.bigLossesToLaterSeat == .init(count: 1, net: -300))
    #expect(patterns.bigLossesToEarlierSeat == .init(count: 1, net: -150))
    #expect(patterns.seats.map(\.position) == PlayPatterns.seatOrder)
    #expect(patterns.seats.first { $0.position == .button }?.tally == .init(count: 2, net: -110))
    let ines = TableSettings().opponents.first { $0.id == 2 }!.name
    #expect(patterns.opponents.first?.name == ines && patterns.opponents.first?.tally == .init(count: 1, net: -300))
    #expect(PlayPatterns(ledger: hands, table: nil).hands == 6)
}

@Test func patternsCountOpeningsAndRaisesFacedFromActions() {
    let hands = [
        // Folded to you under the gun; you raise.
        LedgerFixtures.hand(0, position: .underTheGun, actions: [LedgerFixtures.act(0, .raise, paid: 5)]),
        // Folded to you under the gun; you fold.
        LedgerFixtures.hand(1, position: .underTheGun, actions: [LedgerFixtures.act(0, .fold)]),
        // Someone raised first; you call.
        LedgerFixtures.hand(
            2, position: .button,
            actions: [LedgerFixtures.act(3, .raise, paid: 5), LedgerFixtures.act(0, .call, paid: 5)]),
        // Someone called first; neither an open chance nor a raise faced.
        LedgerFixtures.hand(
            3, position: .button,
            actions: [LedgerFixtures.act(3, .call, paid: 2), LedgerFixtures.act(0, .raise, paid: 8)]),
        // Saved before actions were recorded.
        LedgerFixtures.hand(4, position: .underTheGun, actions: nil),
    ]
    let patterns = PlayPatterns(ledger: hands, table: .strongest)
    #expect(patterns.trackedHands == 4)
    let early = patterns.openings.first { $0.position == .underTheGun }!
    #expect(early.chances == 2 && early.raised == 1 && early.share == 0.5)
    #expect(early.standardShare > 0 && early.standardShare < 1)
    #expect(patterns.openings.first { $0.position == .button }?.chances == 0)
    #expect(patterns.facingRaise == .init(chances: 1, called: 1, raised: 0))
    #expect(!patterns.openings.contains { $0.position == .bigBlind })
}

@Test func runningAverageUsesTheNewestWindowAndStaysSmall() {
    let count = 1_000
    let values = (0..<count).map { Double($0 < count / 2 ? -4 : 2) }
    let points = PlayPatterns.rolling(values, window: PlayPatterns.averageWindow)
    #expect(points.count <= PlayPatterns.chartPoints + 1)
    #expect(points.first?.index == PlayPatterns.averageWindow / PlayPatterns.windowFractionBeforeLine)
    #expect(points.last?.index == count)
    #expect(PlayPatterns.rolling([5, 7], window: PlayPatterns.averageWindow).map(\.index) == [2])
    #expect(points.first?.value == -4 && points.last?.value == 2)
    let hands = values.enumerated().map { LedgerFixtures.hand($0.offset, net: Int($0.element)) }
    let patterns = PlayPatterns(ledger: hands, table: nil)
    #expect(patterns.recentPerHand == 2 && patterns.earlierPerHand != nil)
}

@Test func leaksRankByCostlyCountAndShowTrendsOnlyWithEnoughGrades() {
    let window = PlayPatterns.trendWindow
    func grades(_ rule: CoachRule, _ verdict: StoredVerdict, _ count: Int) -> [LedgerHand.Grade] {
        Array(repeating: .init(street: "Flop", verdict: verdict, rule: rule), count: count)
    }
    // Earlier window: 20 costly calls of a raise in 100. Recent window: none.
    let earlier = grades(.callingARaise, .costly, 20) + grades(.kickerTrouble, .wellPlayed, window - 20)
    let recent = grades(.kickerTrouble, .costly, 5) + grades(.kickerTrouble, .wellPlayed, window - 5)
    let hands = [
        LedgerFixtures.hand(0, grades: earlier), LedgerFixtures.hand(1, grades: recent),
    ]
    let patterns = PlayPatterns(ledger: hands, table: nil)
    #expect(patterns.leaks.map(\.rule) == [.callingARaise, .kickerTrouble])
    #expect(patterns.leaks.map(\.trend) == [.improving, .worse])
    let few = PlayPatterns(ledger: [LedgerFixtures.hand(0, grades: earlier)], table: nil)
    #expect(few.leaks.allSatisfy { $0.trend == nil })
    #expect(patterns.gradedDecisions == 2 * window && patterns.costlyShare == 25.0 / Double(2 * window))
}

@MainActor @Test func ledgerKeepsEveryHandPastTheDetailedCapAndSurvivesReload() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    let total = HistoryStore.maximumHands + 25
    for index in 0..<total {
        store.append(
            HistoryFixtures.record(
                number: index, date: HistoryFixtures.referenceDate.addingTimeInterval(Double(index)), net: index % 7 - 3
            ))
    }
    #expect(store.records.count == HistoryStore.maximumHands)
    #expect(store.ledger.count == total)
    let reloaded = HistoryStore(directory: directory)
    #expect(reloaded.ledger == store.ledger)
    #expect(reloaded.ledger.reduce(0) { $0 + $1.netChips } == store.lifetimeNetChips)
}

@MainActor @Test func ledgerSkipsACutShortLineAndKeepsAppendingOnANewLine() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    HistoryFixtures.records.prefix(2).forEach(store.append)
    let handle = try FileHandle(forWritingTo: store.ledgerURL)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"id\":\"cut".utf8))
    try handle.close()
    let reopened = HistoryStore(directory: directory)
    #expect(reopened.ledger.count == 2)
    #expect(reopened.takeNotice()?.contains("could not be read") == true)
    reopened.append(HistoryFixtures.records[2])
    let again = HistoryStore(directory: directory)
    #expect(again.ledger.count == 3)
}

@MainActor @Test func ledgerStartsFromDetailedHandsSavedBeforeItExisted() throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    HistoryFixtures.records.forEach(store.append)
    try FileManager.default.removeItem(at: store.ledgerURL)
    let upgraded = HistoryStore(directory: directory)
    #expect(upgraded.ledger.count == HistoryFixtures.records.count)
    #expect(upgraded.ledger.map(\.date) == upgraded.ledger.map(\.date).sorted())
    #expect(upgraded.ledger.allSatisfy { $0.actions == nil && $0.startingStack == nil })
    let lost = try #require(upgraded.ledger.first { $0.netChips < 0 })
    let marla = TableSettings().opponents.first { $0.name == "Marla" }!.id
    #expect(lost.winners == [marla] && lost.pot == 25 && lost.showdown)
    #expect(upgraded.ledger.first { $0.netChips > 0 }?.winners == [TableSettings.humanSeat])
    #expect(upgraded.ledger.allSatisfy { $0.tableKind == .mixed })
    upgraded.clear()
    #expect(!FileManager.default.fileExists(atPath: upgraded.ledgerURL.path))
    #expect(HistoryStore(directory: directory).ledger.isEmpty)
}

@MainActor @Test func liveHandsRecordActionsTableAndPotInTheLedger() async throws {
    let directory = HistoryFixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    var settings = TableSettings()
    settings.setTable(.strongest)
    settings.coach = .off
    settings.timer = .off
    let session = try GameSession(
        settings: settings, seed: HistoryFixtures.seed, actionPause: 0, boardPause: 0, historyStore: store)
    defer { session.stop() }
    let hands = 3
    for _ in 0..<hands {
        if session.needsTopUp { session.topUp() }
        await session.startHand()
        var steps = 0
        while !session.isComplete {
            steps += 1
            try #require(steps < HistoryFixtures.decisionLimit)
            let legal = try #require(session.humanLegalActions)
            await session.act(legal.canCheck ? .check : .call)
        }
        await session.continueAfterReview()
    }
    #expect(store.ledger.count == hands)
    for (hand, record) in zip(store.ledger, store.records.reversed()) {
        #expect(hand.id == record.id && hand.netChips == record.netChips)
        #expect(hand.tableKind == .strongest && hand.startingStack == settings.startingStack)
        let actions = try #require(hand.actions)
        #expect(actions.contains { $0.seat == TableSettings.humanSeat })
        #expect(hand.pot > 0 && !hand.winners.isEmpty)
    }
}

@Test func patternsTrackBBPer100AndRankLeaksByEVLoss() throws {
    let base = Date(timeIntervalSince1970: 1_700_000_000)
    // Hand 1: BB=10, won +20 (+2 BB), costly callingARaise with 2.5 BB EV loss.
    // Hand 2: BB=20, lost -20 (-1 BB), costly kickerTrouble with 4.0 BB EV loss (fewer costly counts, larger EV loss).
    let hands: [LedgerHand] = [
        LedgerHand(
            id: UUID(), date: base, table: TableKind.pros.rawValue, startingStack: 200,
            position: .button, cards: [], board: [], netChips: 20,
            pot: 40, showdown: false, winners: [0], opponents: [], actions: nil,
            grades: [
                .init(street: "Turn", verdict: .costly, rule: .callingARaise, evLossBB: 1.5),
                .init(street: "River", verdict: .costly, rule: .callingARaise, evLossBB: 1.0),
            ],
            bigBlind: 10),
        LedgerHand(
            id: UUID(), date: base.addingTimeInterval(60), table: TableKind.pros.rawValue, startingStack: 1000,
            position: .cutoff, cards: [], board: [], netChips: -20,
            pot: 80, showdown: true, winners: [1], opponents: [], actions: nil,
            grades: [
                .init(street: "River", verdict: .costly, rule: .kickerTrouble, evLossBB: 4.0),
                .init(street: "Turn", verdict: .wellPlayed, rule: .kickerTrouble, evLossBB: 0.0),
            ],
            bigBlind: 20),
    ]
    let patterns = PlayPatterns(ledger: hands, table: nil)
    // Total BB = +2 - 1 = +1 BB over 2 hands => +50 BB/100.
    #expect(abs(patterns.bbPer100 - 50.0) < 0.01)
    // kickerTrouble lost 4.0 BB vs callingARaise's 2.5 BB, so kickerTrouble ranks first!
    let top = try #require(patterns.leaks.first)
    #expect(top.rule == .kickerTrouble)
    #expect(abs(top.totalEVLossBB - 4.0) < 0.01)
    #expect(top.opportunities == 2 && top.costly == 1)
}
