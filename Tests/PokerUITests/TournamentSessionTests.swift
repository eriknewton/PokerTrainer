import Foundation
import PokerCore
@testable import PokerUI
import Testing

private enum Limits {
    static let decisions = 1_000
    static let hands = 400
    static let seeds: ClosedRange<UInt64> = 1...60
}

@MainActor private func tournamentSettings() -> TableSettings {
    var settings = TableSettings()
    settings.game = .tournament
    settings.timer = .off
    settings.coach = .off
    return settings
}

/// Plays your decisions passively (check, else fold) until the hand ends.
@MainActor private func foldThrough(_ session: GameSession) async throws {
    var steps = 0
    while !session.isComplete {
        steps += 1
        try #require(steps < Limits.decisions)
        try #require(session.errorMessage == nil, "\(session.errorMessage ?? "")")
        let legal = try #require(session.humanLegalActions)
        await session.act(legal.canCheck ? .check : .fold)
        if session.reviewPresented { await session.continueAfterReview() }
    }
}

@Test func settingsWithoutTheGameKeyLoadAsACashGame() throws {
    let saved = Data(
        """
        {"opponents":[{"id":3,"name":"Marla","personality":"Calls a lot","skill":"beginner"},
        {"id":1,"name":"Otis","personality":"Cautious","skill":"regular"},
        {"id":2,"name":"Ines","personality":"Aggressive","skill":"regular"},
        {"id":4,"name":"Bram","personality":"Wild","skill":"beginner"},
        {"id":5,"name":"Suki","personality":"Solid","skill":"strong"}],
        "timer":15,"coach":"After each hand"}
        """.utf8)
    let decoded = try JSONDecoder().decode(TableSettings.self, from: saved)
    #expect(decoded.game == .cash)
    #expect(decoded.startingStack == BuyIn.standard.rawValue * TableSettings.bigBlind)
    var tournament = decoded
    tournament.game = .tournament
    let roundTrip = try JSONDecoder().decode(TableSettings.self, from: JSONEncoder().encode(tournament))
    #expect(roundTrip.game == .tournament)
    #expect(roundTrip.startingStack == TournamentRules.startingChips)
}

@Test func finishingPlacesAndPayoutWording() {
    #expect(TournamentResult.ordinal(1) == "1st" && TournamentResult.ordinal(2) == "2nd")
    #expect(TournamentResult.ordinal(3) == "3rd" && TournamentResult.ordinal(6) == "6th")
    #expect(TournamentResult.ordinal(11) == "11th" && TournamentResult.ordinal(22) == "22nd")
    let winner = TournamentResult(place: 1, players: 6)
    #expect(winner.headline == "You won the tournament" && winner.share == 0.65 && winner.isPaid)
    #expect(winner.detail == "1st place is paid: 65% of the prize.")
    let second = TournamentResult(place: 2, players: 6)
    #expect(second.headline == "You finished 2nd of 6" && second.share == 0.35)
    let third = TournamentResult(place: 3, players: 6)
    #expect(!third.isPaid && third.detail == "Outside the paid places: the top 2 are paid.")
}

@MainActor @Test func headsUpLossFinishesSecond() async throws {
    let stack = TournamentRules.startingChips
    let blind = TournamentRules.levels[0].big
    var lost: TournamentResult?
    for seed in Limits.seeds where lost == nil {
        // You hold one big blind against one opponent: every hand you are dealt in is all in.
        let session = try GameSession(
            settings: tournamentSettings(), seed: seed, actionPause: 0, boardPause: 0,
            initialStacks: [blind, 0, 0, 0, 0, stack * 2], initialButton: 5)
        defer { session.stop() }
        await session.startHand()
        try await foldThrough(session)
        #expect(session.playersLeft <= 2)
        guard let result = session.tournamentResult else { continue }
        if result.place == 2 {
            lost = result
            #expect(session.result.contains("You are out in 2nd place."))
            #expect(!session.needsTopUp)
            let hands = session.handNumber
            await session.startHand()
            #expect(session.handNumber == hands, "no hand is dealt after the tournament ends")
        }
    }
    #expect(lost == TournamentResult(place: 2, players: 6))
}

@MainActor @Test func lastPlayerStandingWins() async throws {
    let blind = TournamentRules.levels[0].big
    var finished = false
    for seed in Limits.seeds where !finished {
        // The opponent holds one big blind; you have plenty.
        let session = try GameSession(
            settings: tournamentSettings(), seed: seed, actionPause: 0, boardPause: 0,
            initialStacks: [TournamentRules.startingChips, 0, 0, 0, 0, blind], initialButton: 0)
        defer { session.stop() }
        await session.startHand()
        // Call the opponent's all-in so the hand is shown down.
        var steps = 0
        while !session.isComplete {
            steps += 1
            try #require(steps < Limits.decisions)
            let legal = try #require(session.humanLegalActions)
            await session.act(legal.canCheck ? .check : .call)
        }
        if let result = session.tournamentResult {
            finished = true
            #expect(result.place == 1 && result.isPaid)
            #expect(session.places[5] == 2)
            #expect(session.result.contains("is out in 2nd place."))
        }
    }
    #expect(finished)
}

@MainActor @Test func tournamentPlaysToTheEndWithRisingBlindsAndRecordsHands() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = HistoryStore(directory: directory)
    let session = try GameSession(
        settings: tournamentSettings(), seed: 0x70E5, actionPause: 0, boardPause: 0, historyStore: store)
    defer { session.stop() }
    var bigBlinds: Set<Int> = []
    var hands = 0
    while !session.isTournamentOver, hands < Limits.hands {
        hands += 1
        await session.startHand()
        try #require(session.errorMessage == nil, "\(session.errorMessage ?? "")")
        #expect(session.bigBlind == TournamentRules.level(forHand: session.handNumber).big)
        bigBlinds.insert(session.bigBlind)
        // Out players are never dealt in or asked to act, and chips are never added.
        if !session.isComplete {
            for seat in session.seats where seat.isOut { #expect(seat.cards.isEmpty && seat.folded) }
        }
        try await foldThrough(session)
        #expect(session.seats.reduce(0) { $0 + $1.stack } == TournamentRules.startingChips * TableRules.trainerSeats)
    }
    let result = try #require(session.tournamentResult)
    #expect((1...TableRules.trainerSeats).contains(result.place))
    #expect(result.isPaid == (result.place <= TournamentRules.placesPaid))
    #expect(bigBlinds.count > 1, "the blinds rose")
    // Every player out has a distinct place below everyone still in.
    let places = Array(session.places.values)
    #expect(Set(places).count == places.count)
    // History: every hand is marked as a tournament hand with its big blind; none touches the bankroll.
    #expect(store.records.count == session.handNumber)
    #expect(store.records.allSatisfy { $0.isTournament && $0.bigBlind != nil })
    #expect(store.ledger.allSatisfy { $0.isTournament && $0.bigBlind != nil })
    #expect(store.lifetimeNetChips == 0)
    #expect(HistorySummary(records: store.records).netChips == 0)
    // Patterns measured in chips leave tournament hands out.
    #expect(PlayPatterns(ledger: store.ledger, table: nil).hands == 0)
    // The pros' read still learns from them.
    #expect(GameSession.read(from: store.ledger).hands > 0)
}

@MainActor @Test func levelLineCountsDownToTheNextBlinds() throws {
    let session = try GameSession(settings: tournamentSettings(), seed: 1, actionPause: 0, boardPause: 0)
    defer { session.stop() }
    #expect(session.levelLine == "Level 1 · up in \(TournamentRules.handsPerLevel) hands")
    #expect(session.bigBlind == TournamentRules.levels[0].big)
    #expect(session.isTournament && !session.needsTopUp)
    var cash = tournamentSettings()
    cash.game = .cash
    let cashSession = try GameSession(settings: cash, seed: 1, actionPause: 0, boardPause: 0)
    defer { cashSession.stop() }
    #expect(cashSession.bigBlind == TableSettings.bigBlind && cashSession.smallBlind == TableSettings.smallBlind)
}

@Test func ledgerAndRecordsWithoutTheNewFieldsStillDecode() throws {
    let hand = LedgerHand(
        table: "Mixed", startingStack: 200, position: .button, cards: [], board: [], netChips: 4, pot: 6,
        showdown: false, winners: [0], opponents: [], actions: [], grades: [])
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(hand)) as? [String: Any])
    object["bigBlind"] = nil
    object["seatsIn"] = nil
    let decoded = try JSONDecoder().decode(LedgerHand.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.bigBlind == nil && !decoded.isTournament)
    let tournamentHand = LedgerHand(
        table: GameKind.tournamentTableName, startingStack: TournamentRules.startingChips, position: .button,
        cards: [], board: [], netChips: 900, pot: 1_200, showdown: false, winners: [0], opponents: [], actions: [],
        grades: [.init(street: "Before the flop", verdict: .costly, rule: .allInOrFold)], bigBlind: 100)
    let patterns = PlayPatterns(ledger: [hand, tournamentHand], table: nil)
    #expect(patterns.hands == 1 && patterns.net == 4)
    #expect(patterns.gradedDecisions == 1 && patterns.leaks.first?.rule == .allInOrFold)
    let record = HandRecord(
        handNumber: 1, cards: [], position: .button, board: [], netChips: 4, result: "", opponents: [],
        decisions: [])
    var recordObject = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    recordObject["tournament"] = nil
    let oldRecord = try JSONDecoder().decode(
        HandRecord.self, from: JSONSerialization.data(withJSONObject: recordObject))
    #expect(!oldRecord.isTournament && oldRecord.bigBlind == nil)
    // Rebuilding a LedgerHand from a tournament HandRecord preserves isTournament and bigBlind.
    let tournamentRecord = HandRecord(
        handNumber: 1, cards: [], position: .button, board: [], netChips: 200, result: "You win 200",
        opponents: [], decisions: [], tournament: true, bigBlind: 100)
    let rebuilt = LedgerHand(record: tournamentRecord)
    #expect(rebuilt.isTournament && rebuilt.bigBlind == 100)
}
