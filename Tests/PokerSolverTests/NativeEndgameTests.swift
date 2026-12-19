import Foundation
import PokerCore
import PokerSolver
@testable import PokerUI
import Testing

/// Tests that run the real native library (`Solver/endgame`), not a fake. The text contract they
/// exercise must match `Solver/PROTOCOL.md`.
private enum NativeEndgameTest {
    static let seed: UInt64 = 0x51A7E
    /// Enough hands at the Strongest table for the Strong players to reach the turn against one other
    /// player many times; each calculation is a fraction of a second on a Mac.
    static let sessionHands = 60
    static let stepLimit = 1_000
    /// A calculation should finish well inside the time limit its request carries
    /// (`EndgameTuning.turnSeconds`); one second of slack covers a busy Mac.
    static let slackSeconds = 1.0
    /// Shares of the untidy human's decisions: 30% bet or raise when allowed, 10% fold when facing a bet.
    static let wagerShare = 0.30
    static let foldAbove = 0.90
    /// The untidy human's bets run from the smallest legal amount up to five times it.
    static let largestWagerMultiple = 5
    /// At most one qualified decision in ten may fall back to the ordinary rules.
    static let fallbackOneIn = 10
    /// Between saved requests; must match the separator `Solver/PhoneBench` splits on.
    static let requestSeparator = "\n---\n"
    static func fixture(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Solver/fixtures/\(name)"), encoding: .utf8)
    }
}

@Test func nativeLibraryAnswersTheSharedExampleRequest() throws {
    let answer = try EndgameCodec.decode(NativeEndgameEngine().query(NativeEndgameTest.fixture("example-request.txt")))
    #expect(answer.node == .decision)
    #expect(answer.actor == .second)
    #expect(answer.actions.prefix(2) == [.fold, .call])
    // Every hand the second player was given has a row, including ones that rarely reach this point.
    #expect(answer.strategy.count == 4)
    // Three nines cannot be beaten by any hand the bettor is listed with, so it never folds.
    let nines = try #require(answer.strategy.first { $0.cards.allSatisfy { $0.description.hasPrefix("9") } })
    #expect(nines.probabilities[0] < EndgameCodec.probabilityTolerance)
}

@Test func nativeLibraryReportsNonsenseAsAnErrorTheCodecRejects() throws {
    let text = try NativeEndgameEngine().query("version=1\nboard=Kc9h7d")
    #expect(text.contains("status=error"))
    #expect(throws: (any Error).self) { try EndgameCodec.decode(text) }
}

/// Wraps the real engine and keeps every answer, so a session test can report what the calculations cost.
private final class RecordingEndgame: EndgameEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [(board: [Card], answer: EndgameAnswer)] = []
    private var failures: [String] = []
    private var calculated: [String] = []
    private let native = NativeEndgameEngine()
    func query(_ request: String) throws -> String {
        let text = try native.query(request)
        let board = (try? EndgameCodec.decodeRequest(request).board) ?? []
        lock.withLock {
            if let answer = try? EndgameCodec.decode(text) {
                kept.append((board, answer))
                if answer.solved { calculated.append(request) }
            } else {
                failures.append(
                    text.split(separator: "\n").first { $0.hasPrefix("error=") }.map(String.init) ?? "unreadable")
            }
        }
        return text
    }
    var refused: [String] { lock.withLock { failures } }
    /// Every request that made the library calculate, in order: the workload a phone timing run replays.
    var calculatedRequests: [String] { lock.withLock { calculated } }
    /// Calculations actually run (not answers reused from a kept one) for boards of the given size.
    func solves(board: Int) -> [EndgameAnswer] {
        lock.withLock { kept.filter { $0.board.count == board && $0.answer.solved }.map(\.answer) }
    }
    /// Turn calculations run again while the same hand was already on the river. The library keeps the
    /// turn's calculation beside the river's precisely so that this stays at zero.
    var turnsRecalculatedOnTheRiver: Int {
        lock.withLock {
            kept.indices.dropFirst().filter { index in
                let previous = kept[index - 1]
                let current = kept[index]
                return current.answer.solved && current.board.count == PokerRules.turnBoardCards
                    && previous.board.count == PokerRules.riverBoardCards
                    && Array(previous.board.prefix(PokerRules.turnBoardCards)) == current.board
            }.count
        }
    }
}

/// The human here is deliberately untidy: mostly checking and calling, sometimes betting or raising an
/// arbitrary legal amount, sometimes folding. Arbitrary amounts are what a real player produces and are
/// exactly what the calculation's fixed bet sizes do not contain.
@MainActor @Test func strongestTablePlaysRealCalculatedDecisionsAgainstAnUntidyHuman() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var settings = TableSettings()
    settings.setStrongestTable(true)
    settings.timer = .off
    settings.coach = .off
    settings.sounds = false
    let native = RecordingEndgame()
    let session = try GameSession(
        settings: settings, seed: NativeEndgameTest.seed, actionPause: 0, boardPause: 0,
        historyStore: HistoryStore(directory: directory), endgame: native)
    defer { session.stop() }
    var human = SeededGenerator(seed: NativeEndgameTest.seed)
    var total = settings.startingStack * TableRules.trainerSeats
    for _ in 0..<NativeEndgameTest.sessionHands {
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
            try #require(steps < NativeEndgameTest.stepLimit)
            try #require(session.errorMessage == nil)
            let legal = try #require(session.humanLegalActions)
            let roll = Double.random(in: 0..<1, using: &human)
            let action: PlayerAction
            if roll < NativeEndgameTest.wagerShare, let range = legal.betRange ?? legal.raiseRange {
                // Low amounts are far more common than large ones, as at a real table.
                let reach = min(range.upperBound, range.lowerBound * NativeEndgameTest.largestWagerMultiple)
                let amount = Int.random(in: range.lowerBound...reach, using: &human)
                action = legal.betRange != nil ? .bet(amount) : .raise(to: amount)
            } else if roll > NativeEndgameTest.foldAbove, !legal.canCheck {
                action = .fold
            } else {
                action = legal.canCheck ? .check : .call
            }
            await session.act(action)
        }
        #expect(session.errorMessage == nil)
        #expect(session.seats.reduce(session.pot) { $0 + $1.stack } == total)
    }
    func report(_ name: String, _ answers: [EndgameAnswer]) {
        let seconds = answers.map(\.seconds).sorted()
        guard let longest = seconds.last else {
            print("native endgame \(name): no calculations")
            return
        }
        print(
            "native endgame \(name): \(answers.count) calculations, median \(seconds[seconds.count / 2]) s, longest \(longest) s, "
                + "largest gap \(answers.map(\.gap).max()!) %, most memory \(answers.map(\.memory).max()!) MB, "
                + "stopped by the clock \(answers.filter { $0.gap > EndgameTuning.target }.count)")
    }
    // Set POKER_ENDGAME_REQUESTS to a file path to save this session's calculations for the phone
    // timing app (Solver/PhoneBench), which replays them on the device.
    if let path = ProcessInfo.processInfo.environment["POKER_ENDGAME_REQUESTS"] {
        try native.calculatedRequests.joined(separator: NativeEndgameTest.requestSeparator).write(
            toFile: path, atomically: true, encoding: .utf8)
    }
    report("turn", native.solves(board: PokerRules.turnBoardCards))
    report("river", native.solves(board: PokerRules.riverBoardCards))
    print(
        "native endgame: \(session.endgameDecisions) decisions, \(session.endgameFallbacks) fallbacks, refused: \(native.refused)"
    )
    #expect(session.endgameDecisions > 0)
    #expect(native.turnsRecalculatedOnTheRiver == 0)
    // A fallback is allowed (it costs strength, never correctness) but must stay the exception.
    #expect(session.endgameFallbacks * NativeEndgameTest.fallbackOneIn <= session.endgameDecisions)
    #expect(session.longestEndgameSolveSeconds < EndgameTuning.turnSeconds + NativeEndgameTest.slackSeconds)
}
