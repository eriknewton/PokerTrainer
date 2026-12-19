import Foundation
import PokerCore
@testable import PokerUI
import Testing

private enum EndgameSessionTest {
    static let seed: UInt64 = 0xE0D6A4E
    static let replayHands = 60
    static let enduranceHands = 200
    static let stepLimit = 1_000
    static let solveSeconds = 0.25
    static let coachWait: Duration = .seconds(30)
    static let poll: Duration = .milliseconds(10)
    static let smallBet = 2
    static let clockTolerance = 0.000001
    @MainActor static func settings(coach: CoachLevel = .off) -> TableSettings {
        var settings = TableSettings()
        settings.setStrongestTable(true)
        settings.timer = .off
        settings.coach = coach
        settings.sounds = false
        return settings
    }
    static func hands(_ values: [WeightedCombination]) -> String {
        values.map { $0.cards.map(\.description).joined() + ":\($0.weight)" }.joined(separator: ",")
    }
    static func response(_ spot: EndgameSpot, betOnly: [Card]? = nil) -> String {
        let complete = spot.line.last == .call || spot.line.suffix(TableRules.minimumSeats) == [.check, .check]
        let node = complete ? (spot.board.count == PokerRules.turnBoardCards ? "chance" : "terminal") : "decision"
        let first = spot.line.count % TableRules.minimumSeats == 0
        let actor = first ? "first" : "second"
        let choices: String
        let probabilities: (WeightedCombination) -> String
        if let betOnly {
            choices = "x,b\(smallBet)"
            probabilities = { Set($0.cards) == Set(betOnly) ? "0/1" : "1/0" }
        } else {
            choices = spot.line.last == nil || spot.line.last == .check ? "x" : "c"
            probabilities = { _ in "1" }
        }
        let strategy = (first ? spot.first : spot.second).map {
            $0.cards.map(\.description).joined() + ":" + probabilities($0)
        }.joined(separator: ";")
        return """
            version=1
            status=ok
            solved=1
            seconds=\(solveSeconds)
            iterations=1
            gap=0.5
            memory=1
            node=\(node)
            actor=\(actor)
            actions=\(choices)
            first=\(hands(spot.first))
            second=\(hands(spot.second))
            strategy=\(strategy)

            """
    }
    @MainActor static func scriptedRiver() throws -> TableEngine {
        let settings = settings()
        var table = try TableEngine(
            players: (0..<TableRules.trainerSeats).map { seat in
                TablePlayer(
                    id: "\(seat)", displayName: seat == 0 ? "You" : settings.opponents.first { $0.id == seat }!.name,
                    stack: settings.startingStack)
            },
            configuration: .init(
                smallBlind: TableSettings.smallBlind, bigBlind: TableSettings.bigBlind,
                startingStack: settings.startingStack))
        try table.startHand(seed: seed)
        while table.state != .river {
            if let actor = table.actingSeat, let legal = table.legalActions {
                try table.apply(actor == 0 || actor == 5 ? (legal.canCheck ? .check : .call) : .fold, by: actor)
            } else {
                try table.advance()
            }
        }
        return table
    }
}

private struct ThrowingEndgame: EndgameEngine {
    func query(_ request: String) throws -> String { throw EndgameError.unusableAnswer }
}
private struct MalformedEndgame: EndgameEngine {
    func query(_ request: String) throws -> String { "status=ok\nnode=decision\n" }
}
private final class ScriptedSessionEndgame: EndgameEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String] = []
    private var onMain = false
    let script: @Sendable (EndgameSpot) throws -> String
    init(script: @escaping @Sendable (EndgameSpot) throws -> String = { EndgameSessionTest.response($0) }) {
        self.script = script
    }
    var requests: [String] { lock.withLock { records } }
    var queriedOnMain: Bool { lock.withLock { onMain } }
    func query(_ request: String) throws -> String {
        lock.withLock {
            records.append(request)
            onMain = onMain || Thread.isMainThread
        }
        return try script(EndgameCodec.decodeRequest(request))
    }
}

@MainActor @Test func endgameFailedEnginesReplaySixtyHandsExactly() async throws {
    let settings = EndgameSessionTest.settings()
    let baseline = try GameSession(settings: settings, seed: EndgameSessionTest.seed, actionPause: 0, boardPause: 0)
    let throwing = try GameSession(
        settings: settings, seed: EndgameSessionTest.seed, actionPause: 0, boardPause: 0, endgame: ThrowingEndgame())
    let malformed = try GameSession(
        settings: settings, seed: EndgameSessionTest.seed, actionPause: 0, boardPause: 0, endgame: MalformedEndgame())
    let sessions = [baseline, throwing, malformed]
    defer { for session in sessions { session.stop() } }
    for _ in 0..<EndgameSessionTest.replayHands {
        for session in sessions {
            if session.needsTopUp { session.topUp() }
            await session.startHand()
        }
        var steps = 0
        while !baseline.isComplete {
            steps += 1
            try #require(steps < EndgameSessionTest.stepLimit)
            let legal = try #require(baseline.humanLegalActions)
            let action: PlayerAction = legal.canCheck ? .check : .call
            for session in sessions {
                #expect(session.snapshot == baseline.snapshot)
                try #require(session.humanLegalActions?.contains(action) == true)
            }
            for session in sessions { await session.act(action) }
        }
        for session in sessions {
            #expect(session.isComplete && session.errorMessage == nil)
            #expect(session.handEvents == baseline.handEvents)
            #expect(session.snapshot == baseline.snapshot)
        }
    }
    #expect(throwing.endgameFallbacks > 0 && malformed.endgameFallbacks == throwing.endgameFallbacks)
    #expect(throwing.endgameDecisions == 0 && malformed.endgameDecisions == 0 && baseline.endgameDecisions == 0)
    #expect(throwing.longestEndgameSolveSeconds == 0)
}

@MainActor @Test func endgameTwoHundredHandsConserveChipsFinishAndRecordHistory() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let history = HistoryStore(directory: directory)
    let native = ScriptedSessionEndgame()
    let settings = EndgameSessionTest.settings()
    let session = try GameSession(
        settings: settings, seed: EndgameSessionTest.seed, actionPause: 0, boardPause: 0,
        historyStore: history, endgame: native)
    defer { session.stop() }
    var total = settings.startingStack * TableRules.trainerSeats
    for hand in 0..<EndgameSessionTest.enduranceHands {
        if session.needsTopUp {
            session.topUp()
            total += settings.startingStack
        }
        total +=
            session.seats.filter { $0.id != TableSettings.humanSeat && $0.stack == 0 }.count * settings.startingStack
        await session.startHand()
        var steps = 0
        while !session.isComplete {
            steps += 1
            try #require(steps < EndgameSessionTest.stepLimit)
            try #require(session.errorMessage == nil)
            #expect(session.seats.reduce(session.pot) { $0 + $1.stack } == total)
            let legal = try #require(session.humanLegalActions)
            await session.act(legal.canCheck ? .check : .call)
        }
        #expect(session.errorMessage == nil)
        #expect(session.seats.reduce(session.pot) { $0 + $1.stack } == total)
        #expect(history.records.count == hand + 1)
        #expect(Set(history.records.map(\.handNumber)).count == hand + 1)
    }
    #expect(session.endgameDecisions > 0)
    #expect(session.longestEndgameSolveSeconds == EndgameSessionTest.solveSeconds)
    #expect(!native.queriedOnMain)
}

@MainActor @Test func endgameBetHandsReachLiveReadoutAndCoach() async throws {
    let table = try EndgameSessionTest.scriptedRiver()
    let own = try table.policyContext().holeCards
    let native = ScriptedSessionEndgame { spot in
        EndgameSessionTest.response(spot, betOnly: spot.board.count == PokerRules.riverBoardCards ? own : nil)
    }
    let session = try GameSession(
        settings: EndgameSessionTest.settings(coach: .everyDecision), scriptedEngine: table,
        seed: EndgameSessionTest.seed, endgame: native)
    defer { session.stop() }
    await session.runUntilHuman()
    let deadline = ContinuousClock.now.advanced(by: EndgameSessionTest.coachWait)
    while session.advice == nil && ContinuousClock.now < deadline { try await Task.sleep(for: EndgameSessionTest.poll) }
    let advice = try #require(session.advice)
    #expect(session.endgameDecisions == 1)
    #expect(advice.assumption == "Against the hands Suki would bet this way.")
    guard case .weighted(let hands) = advice.opponentHands else {
        Issue.record("Missing weighted bet hands")
        return
    }
    #expect(hands.count == 1 && Set(hands[0].cards) == Set(own))
    var random = SeededGenerator(seed: EndgameSessionTest.seed)
    let exact = try EquityCalculator.calculate(
        hero: session.seats[0].cards, board: session.board,
        opponents: [.exact(own)], using: &random)
    #expect(exact.isExact && advice.equity == exact.equity)
    await session.act(.call)
    #expect(session.review?.grade.chanceToWin == advice.equity)
    #expect(session.review?.grade.assumption == advice.assumption)
    for text in [advice.assumption, advice.verdict] {
        #expect(
            text.range(
                of: #"\b(solver|optimal|GTO|equity|pot odds|outs|range|EV|dominated)\b"#,
                options: [.regularExpression, .caseInsensitive]) == nil)
    }
}

private final class EndgameTime: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = 0.0
    private var pauses: [Double] = []
    func advance(_ seconds: Double) { lock.withLock { instant += seconds } }
    var sleeps: [Double] { lock.withLock { pauses } }
    var clock: SessionClock {
        .init(
            now: { self.lock.withLock { self.instant } },
            sleep: { seconds in
                self.lock.withLock {
                    self.pauses.append(seconds)
                    self.instant += seconds
                }
            })
    }
}

@MainActor @Test func endgameCalculationOverlapsOpponentPause() async throws {
    let fast = 0.2
    let slow = 2.0  // One calculation shorter and one longer than the existing 0.7s pause.
    for duration in [fast, slow] {
        let table = try EndgameSessionTest.scriptedRiver()
        let own = try table.policyContext().holeCards
        let time = EndgameTime()
        let native = ScriptedSessionEndgame { spot in
            // The turn lookup reuses a previous result instantly; time the actual river decision.
            if spot.board.count == PokerRules.riverBoardCards { time.advance(duration) }
            return EndgameSessionTest.response(
                spot, betOnly: spot.board.count == PokerRules.riverBoardCards ? own : nil)
        }
        let session = try GameSession(
            settings: EndgameSessionTest.settings(), scriptedEngine: table,
            seed: EndgameSessionTest.seed, endgame: native, clock: time.clock,
            actionPause: GameSession.Timing.opponentPause)
        await session.runUntilHuman()
        #expect(session.endgameDecisions == 1 && session.isHumanTurn)
        let expected = max(0, GameSession.Timing.opponentPause - duration)
        #expect(abs(time.sleeps.reduce(0, +) - expected) < EndgameSessionTest.clockTolerance)
        if duration > GameSession.Timing.opponentPause { #expect(time.sleeps.isEmpty) }
        session.stop()
    }
}

@MainActor @Test func endgameHumanPreflopEvidenceIsRecordedAndUsed() async throws {
    let settings = EndgameSessionTest.settings()
    var table = try TableEngine(
        players: (0..<TableRules.trainerSeats).map { seat in
            TablePlayer(
                id: "\(seat)", displayName: seat == 0 ? "You" : settings.opponents.first { $0.id == seat }!.name,
                stack: settings.startingStack)
        },
        configuration: .init(
            smallBlind: TableSettings.smallBlind, bigBlind: TableSettings.bigBlind,
            startingStack: settings.startingStack))
    try table.startHand(seed: EndgameSessionTest.seed)
    // Suki raises; GameSession.act records the human's call and the seeded blinds fold behind.
    while table.actingSeat != 5 { try table.apply(.fold, by: table.actingSeat!) }
    let open = TableSettings.bigBlind * 3  // Three big blinds.
    try table.apply(.raise(to: open), by: 5)
    let beforeCall = try table.policyContext()
    let observation = try PolicyObservation(context: beforeCall, action: .call)
    let native = ScriptedSessionEndgame()
    let session = try GameSession(
        settings: settings, scriptedEngine: table, seed: EndgameSessionTest.seed, endgame: native)
    defer { session.stop() }
    await session.act(.call)
    var steps = 0
    while !session.isComplete && native.requests.isEmpty {
        steps += 1
        try #require(steps < EndgameSessionTest.stepLimit)
        let legal = try #require(session.humanLegalActions)
        await session.act(legal.canCheck ? .check : .call)
    }
    let request = try #require(native.requests.first)
    let spot = try EndgameCodec.decodeRequest(request)
    let policy = RuleBasedPolicy(personality: .solid, skill: .strong)
    let expected = try policy.startingHands(
        for: beforeCall.seats[0].position, board: spot.board,
        preflop: observation, seed: EndgameDecision.priorSeed)
    #expect(spot.second == expected)
    #expect(spot.second != policy.playingRange(for: beforeCall.seats[0].position).combinations(excluding: spot.board))
}
