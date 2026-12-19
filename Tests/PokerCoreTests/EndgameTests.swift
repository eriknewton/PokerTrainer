import Foundation
@testable import PokerCore
import Testing

private enum EndgameTest {
    static let seed: UInt64 = 91
    static let stack = 200
    static let smallBlind = 1
    static let bigBlind = 2
    static let draws = 4_000
    static let tolerance = 0.03
    static let strong = RuleBasedPolicy(personality: .solid, skill: .strong)
    static let fixtureBudget = 4.0  // Shared fixture predates the two-second river default.
    static func cards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
    static func fixture(_ name: String) throws -> String {
        // Must match Solver/PROTOCOL.md and Solver/endgame; both implementations read these fixtures.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Solver/fixtures/\(name).txt"), encoding: .utf8)
    }
    static func table(live: Set<Int> = [0, 5], street: HandState = .turn, button: Int = 0) throws -> TableEngine {
        var table = try TableEngine(
            players: (0..<TableRules.trainerSeats).map {
                TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: stack)
            }, configuration: .init(smallBlind: smallBlind, bigBlind: bigBlind, startingStack: stack),
            initialButton: button)
        try table.startHand(seed: seed)
        while table.state != street {
            if let actor = table.actingSeat, let legal = table.legalActions {
                try table.apply(live.contains(actor) ? (legal.canCheck ? .check : .call) : .fold, by: actor)
            } else {
                try table.advance()
            }
        }
        return table
    }
    static func models(_ context: PolicyContext) -> [Int: RuleBasedPolicy] {
        Dictionary(uniqueKeysWithValues: context.seats.indices.map { ($0, strong) })
    }
    static func attempt(_ table: TableEngine, engine: any EndgameEngine, policy: RuleBasedPolicy = strong) throws
        -> EndgameAttempt
    {
        let context = try table.policyContext()
        var random = SeededGenerator(seed: seed)
        return EndgameDecision.attempt(
            engine: engine, context: context, policy: policy, policies: models(context),
            preflop: [:], history: .init(events: table.events), using: &random)
    }
    static func text(_ hands: [WeightedCombination]) -> String {
        hands.map { $0.cards.map(\.description).joined() + ":\($0.weight)" }.joined(separator: ",")
    }
    static func answer(
        _ spot: EndgameSpot, actions: String = "x,b2", probabilities: String = "1/0",
        node: String = "decision", first: [WeightedCombination]? = nil,
        second: [WeightedCombination]? = nil
    ) -> String {
        let first = first ?? spot.first
        let second = second ?? spot.second
        let actor: EndgameActor = spot.line.count % TableRules.minimumSeats == 0 ? .first : .second
        let hands = actor == .first ? first : second
        let strategy = hands.map { $0.cards.map(\.description).joined() + ":" + probabilities }.joined(separator: ";")
        return """
            version=1
            status=ok
            solved=1
            seconds=0.25
            iterations=40
            gap=0.21
            memory=1
            node=\(node)
            first=\(text(first))
            second=\(text(second))
            actor=\(actor.rawValue)
            actions=\(actions)
            strategy=\(strategy)

            """
    }
}

private final class RecordingEndgame: EndgameEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    let script: @Sendable (EndgameSpot) throws -> String
    init(script: @escaping @Sendable (EndgameSpot) throws -> String = { EndgameTest.answer($0) }) {
        self.script = script
    }
    var requests: [String] { lock.withLock { recorded } }
    func query(_ request: String) throws -> String {
        lock.withLock { recorded.append(request) }
        return try script(EndgameCodec.decodeRequest(request))
    }
}

@Test func endgameSharedFixtureAndRoundTrip() throws {
    let request = try EndgameTest.fixture("example-request")
    let spot = EndgameSpot(
        board: EndgameTest.cards("Kc 9h 7d 4s 2c"), pot: 120, stack: 340,
        first: [
            .init(cards: EndgameTest.cards("As Kd"), weight: 1), .init(cards: EndgameTest.cards("Qs Qd"), weight: 0.5),
            .init(cards: EndgameTest.cards("8s 6s"), weight: 1), .init(cards: EndgameTest.cards("Jh Th"), weight: 0.75),
        ],
        second: [
            .init(cards: EndgameTest.cards("Kh Qh"), weight: 1), .init(cards: EndgameTest.cards("9s 9d"), weight: 1),
            .init(cards: EndgameTest.cards("Ah Jh"), weight: 0.5), .init(cards: EndgameTest.cards("7s 6s"), weight: 1),
        ], line: [.bet(80)])
    #expect(try EndgameCodec.encode(spot, tuning: .init(seconds: EndgameTest.fixtureBudget)) == request)
    #expect(try EndgameCodec.decodeRequest(request) == spot)
    let answer = try EndgameCodec.decode(EndgameTest.fixture("example-response"))
    #expect(answer.status == .ok && answer.node == .decision && answer.actor == .second && answer.solved)
    #expect(answer.actions == [.fold, .call, .raise(to: 240), .allIn(to: 340)])
    #expect(answer.first.map(\.weight) == [0.9, 0.05, 0.6])
    #expect(answer.first.map(\.cards) == Array(spot.first.prefix(3)).map(\.cards))
    #expect(answer.second == spot.second)
    #expect(
        answer.strategy.map(\.probabilities) == [
            [0.1, 0.9, 0, 0], [0, 0.2, 0.3, 0.5], [1, 0, 0, 0], [0.95, 0.05, 0, 0],
        ])
    #expect(answer.seconds == 0.01 && answer.rounds == 40 && answer.gap == 0.21 && answer.memory == 1)
    var turn = spot
    turn.board.removeLast()
    turn.line = [.check, .bet(80), .raise(to: 240)]
    turn.first[0] = .init(cards: turn.first[0].cards, weight: 0.123456)  // More precision than the wire permits.
    let encoded = try EndgameCodec.encode(turn, tuning: .init(street: .turn))
    #expect(encoded.contains("AsKd:0.1235"))
    #expect(encoded.contains("line=x,b80,r240\n"))
    #expect(encoded.contains("turnbet=66%\nturnraise=3x\n"))
    #expect(encoded.hasSuffix("seconds=4\n"))
    #expect(try EndgameCodec.encode(spot, tuning: .init(street: .river)).hasSuffix("seconds=2\n"))
}

@Test func endgameMalformedResponsesThrowTypedErrors() throws {
    let response = try EndgameTest.fixture("example-response")
    let required = [
        "version", "status", "solved", "seconds", "iterations", "gap", "memory", "node", "actor", "actions", "first",
        "second", "strategy",
    ]
    var broken = required.map { key in
        response.split(separator: "\n").filter { !$0.hasPrefix(key + "=") }.joined(separator: "\n")
    }
    broken += [
        "status=error\nerror=failed\n", response.replacingOccurrences(of: "0.1/0.9/0/0", with: "0.1/0.1/0/0"),
        response.replacingOccurrences(of: "KhQh", with: "KhKh"), response.replacingOccurrences(of: "KhQh", with: "Kh"),
        response.replacingOccurrences(of: "KhQh", with: "KhZh"),
        response.replacingOccurrences(of: "r240", with: "z240"),
        response.replacingOccurrences(of: "r240", with: "r-1"),
        response.replacingOccurrences(of: "r240", with: "r9999999999999999999999999"),
        response.replacingOccurrences(of: "0.1/0.9/0/0", with: "nan/0.9/0/0"),
        response.replacingOccurrences(of: "0.1/0.9/0/0", with: "-0.1/1.1/0/0"),
        response.replacingOccurrences(of: "0.1/0.9/0/0", with: "0.1/0.9"),
        response.replacingOccurrences(of: "seconds=0.01", with: "seconds=inf"),
        response.replacingOccurrences(of: "iterations=40", with: "iterations=-1"),
        response.replacingOccurrences(of: "solved=1", with: "solved=2"),
        response.replacingOccurrences(of: "version=1", with: "version=2"),
        response.replacingOccurrences(of: "node=decision", with: "node=unknown"),
        response.replacingOccurrences(of: "actor=second", with: "actor=third"),
        response.replacingOccurrences(of: "AsKd:0.9", with: "AsKd:1.1"),
        response.replacingOccurrences(of: "AsKd:0.9", with: "AsKd:0"),
        response.replacingOccurrences(of: "AsKd:0.9", with: "AsKd:nan"),
        response.replacingOccurrences(of: "KhQh:0.1/0.9/0/0;", with: ""),
        response.replacingOccurrences(of: "first=AsKd:0.9,QsQd:0.05,8s6s:0.6", with: "first="),
        response + "seconds=1\n",
    ]
    for text in broken {
        do {
            _ = try EndgameCodec.decode(text)
            Issue.record("Accepted malformed response")
        } catch { #expect(error is EndgameError) }
    }
    #expect(try EndgameCodec.decode(response + "future=ignored\nfuture=alsoIgnored\n") == EndgameCodec.decode(response))
    #expect(try EndgameCodec.decode(response.replacingOccurrences(of: "solved=1", with: "solved=0")).solved == false)
    let spot = try EndgameCodec.decodeRequest(EndgameTest.fixture("example-request"))
    for node in ["chance", "terminal"] {
        let text = EndgameTest.answer(spot, node: node, first: [], second: [])
        let answer = try EndgameCodec.decode(text)
        #expect(answer.actor == nil && answer.actions.isEmpty && answer.strategy.isEmpty)
    }
}

@Test func endgameQualificationTable() throws {
    var thirdActed = try EndgameTest.table(live: [0, 1, 5])
    try thirdActed.apply(.fold, by: 1)
    var thirdContributed = try EndgameTest.table(live: [0, 1, 5])
    for action in [PlayerAction.bet(10), .raise(to: 30), .raise(to: 70), .fold] {
        try thirdContributed.apply(action, by: thirdContributed.actingSeat!)
    }
    let cases: [(TableEngine, RuleBasedPolicy, Bool)] = [
        (thirdContributed, EndgameTest.strong, false),
        (try EndgameTest.table(live: [0, 1, 5]), EndgameTest.strong, false),
        (thirdActed, EndgameTest.strong, false),
        (try EndgameTest.table(), .init(personality: .aggressive, skill: .regular), false),
        (try EndgameTest.table(), .init(personality: .solid, skill: .regular), false),
        (try EndgameTest.table(street: .flop), EndgameTest.strong, false),
        (try EndgameTest.table(), EndgameTest.strong, true),
        (try EndgameTest.table(), .init(personality: .reader, skill: .strong), true),
        (try EndgameTest.table(street: .river), EndgameTest.strong, true),
    ]
    for (table, policy, expected) in cases {
        let engine = RecordingEndgame()
        let result = try EndgameTest.attempt(table, engine: engine, policy: policy)
        #expect(result.qualified == expected)
        #expect(!engine.requests.isEmpty == expected)
    }
    // A seat with no chips at street start cannot create a two-player betting tree.
    let table = try EndgameTest.table()
    let original = table.snapshot(for: table.actingSeat)
    let seats = original.seats.enumerated().map { index, seat in
        SeatSnapshot(
            playerID: seat.playerID, displayName: seat.displayName, stack: index == 0 ? 0 : seat.stack,
            position: seat.position, folded: seat.folded, isAllIn: index == 0, streetBet: seat.streetBet,
            totalContribution: seat.totalContribution, holeCards: seat.holeCards)
    }
    let context = try PolicyContext(
        snapshot: .init(
            state: .turn, seats: seats, button: original.button,
            board: original.board, potTotal: original.potTotal, actingSeat: original.actingSeat),
        legalActions: table.legalActions!, bigBlind: EndgameTest.bigBlind)
    #expect(
        !EndgameDecision.qualifies(context: context, policy: EndgameTest.strong, history: .init(events: table.events)))
    var nextStreet = thirdActed
    while nextStreet.state != .river {
        if let actor = nextStreet.actingSeat {
            try nextStreet.apply(.check, by: actor)
        } else {
            try nextStreet.advance()
        }
    }
    let engine = RecordingEndgame()
    #expect(try EndgameTest.attempt(nextStreet, engine: engine).qualified)
    #expect(engine.requests.count == 1)  // The third-player turn must never be replayed for narrowing.
}

@Test func endgameStreetAccountingAndLineTotals() throws {
    // The button determines whether the human (0) or Strong (5) acts first.
    for button in [0, 5] {
        var table = try EndgameTest.table(button: button)
        let start = try table.policyContext()
        let first = table.actingSeat!
        let startPot = start.pot
        let stack = start.seats.filter { !$0.folded }.map(\.stack).min()!
        let sequences: [[PlayerAction]] = [
            [.bet(10)], [.check, .bet(10)], [.bet(10), .raise(to: 30), .raise(to: 70)],
        ]
        let initial = table
        for actions in sequences {
            table = initial
            for action in actions { try table.apply(action, by: table.actingSeat!) }
            let context = try table.policyContext()
            let round = try #require(
                EndgameRound(context: context, history: .init(events: table.events), street: .turn))
            #expect(round.firstSeat == first && round.secondSeat == (first == 0 ? 5 : 0))
            #expect(round.pot == startPot && round.stack == stack)
            #expect(
                round.line.map(\.token)
                    == actions.map {
                        switch $0 {
                        case .check: "x"
                        case .bet(let n): "b\(n)"
                        case .raise(let n): "r\(n)"
                        default: ""
                        }
                    })
        }
        let round = try #require(EndgameRound(context: start, history: .init(events: initial.events), street: .turn))
        #expect(round.line.isEmpty)
    }
    // A deep player's street total is capped at the smaller starting stack.
    var table = try EndgameTest.table()
    try table.apply(.bet(10), by: table.actingSeat!)
    let snapshot = table.snapshot(for: table.actingSeat)
    let seats = snapshot.seats.enumerated().map { index, seat in
        SeatSnapshot(
            playerID: seat.playerID, displayName: seat.displayName,
            stack: index == snapshot.actingSeat ? 3 : seat.stack,
            position: seat.position, folded: seat.folded, isAllIn: seat.isAllIn, streetBet: seat.streetBet,
            totalContribution: seat.totalContribution, holeCards: seat.holeCards)
    }
    let context = try PolicyContext(
        snapshot: .init(
            state: .turn, seats: seats, button: snapshot.button, board: snapshot.board,
            potTotal: snapshot.potTotal, actingSeat: snapshot.actingSeat), legalActions: table.legalActions!,
        bigBlind: EndgameTest.bigBlind)
    #expect(EndgameRound(context: context, history: .init(events: table.events), street: .turn)?.line == [.bet(3)])
}

@Test func endgamePrivacyAndOwnHandInjection() throws {
    let table = try EndgameTest.table()
    let snapshot = table.snapshot(for: table.actingSeat)
    var requests: [String] = []
    for otherCards in [EndgameTest.cards("As Ad"), EndgameTest.cards("2s 3d")] {
        let seats = snapshot.seats.enumerated().map { index, seat in
            SeatSnapshot(
                playerID: seat.playerID, displayName: seat.displayName, stack: seat.stack, position: seat.position,
                folded: seat.folded, isAllIn: seat.isAllIn, streetBet: seat.streetBet,
                totalContribution: seat.totalContribution,
                holeCards: index == snapshot.actingSeat ? seat.holeCards : otherCards)
        }
        let context = try PolicyContext(
            snapshot: .init(
                state: .turn, seats: seats, button: snapshot.button,
                board: snapshot.board, potTotal: snapshot.potTotal, actingSeat: snapshot.actingSeat),
            legalActions: table.legalActions!, bigBlind: EndgameTest.bigBlind)
        let engine = RecordingEndgame()
        var random = SeededGenerator(seed: EndgameTest.seed)
        _ = EndgameDecision.attempt(
            engine: engine, context: context, policy: EndgameTest.strong,
            policies: EndgameTest.models(context), preflop: [:], history: .init(events: table.events), using: &random)
        requests += engine.requests
    }
    // Invariant: changing only another player's actual cards never changes request bytes.
    #expect(requests.count == 2 && requests[0] == requests[1])
    let context = try table.policyContext()
    let prior = try EndgameTest.strong.startingHands(
        for: context.seats[context.seat].position,
        board: context.board, preflop: nil, seed: EndgameDecision.priorSeed)
    let spot = try EndgameCodec.decodeRequest(requests[0])
    let own = spot.first
    #expect(own == EndgameDecision.includingOwnHand(context.holeCards, in: prior))
    #expect(
        spot.second
            == (try EndgameTest.strong.startingHands(
                for: context.seats[0].position,
                board: context.board, preflop: nil, seed: EndgameDecision.priorSeed)))
    let missing = try #require(
        HandRange.all.combinations(excluding: context.board).first { candidate in
            !prior.contains { Set($0.cards) == Set(candidate.cards) }
        })
    let injected = EndgameDecision.includingOwnHand(missing.cards, in: prior)
    #expect(injected.count == prior.count + 1 && injected.last?.weight == EndgameCodec.minimumWeight)
    #expect(EndgameDecision.includingOwnHand(Array(missing.cards.reversed()), in: injected) == injected)
    #expect(own.allSatisfy { Set($0.cards).isDisjoint(with: context.board) })
}

@Test func endgameChoiceFrequenciesSeedAndPublicWeights() throws {
    let spot = try EndgameCodec.decodeRequest(EndgameTest.fixture("example-request"))
    let answer = try EndgameCodec.decode(EndgameTest.fixture("example-response"))
    let legal = LegalActions(canFold: true, canCheck: false, callAmount: 80, betRange: nil, raiseRange: 160...340)
    let cards = EndgameTest.cards("9d 9s")  // Strategy lookup must ignore card order.
    var random = SeededGenerator(seed: EndgameTest.seed)
    var counts: [String: Int] = [:]
    for _ in 0..<EndgameTest.draws {
        let choice = try EndgameDecision.choose(answer, actor: .second, cards: cards, legal: legal, using: &random)
        counts[String(describing: choice.action), default: 0] += 1
        if choice.action == .call {
            #expect(choice.hands.map(\.weight) == [0.9, 0.2, 0.05])
            #expect(choice.hands.map(\.cards) == [spot.second[0].cards, spot.second[1].cards, spot.second[3].cards])
        }
    }
    for (action, probability) in [(PlayerAction.call, 0.2), (.raise(to: 240), 0.3), (.raise(to: 340), 0.5)] {
        #expect(
            abs(Double(counts[String(describing: action), default: 0]) / Double(EndgameTest.draws) - probability)
                < EndgameTest.tolerance)
    }
    var a = SeededGenerator(seed: EndgameTest.seed)
    var b = SeededGenerator(seed: EndgameTest.seed)
    #expect(
        try EndgameDecision.choose(answer, actor: .second, cards: cards, legal: legal, using: &a)
            == EndgameDecision.choose(answer, actor: .second, cards: cards, legal: legal, using: &b))
    #expect(throws: EndgameError.self) {
        try EndgameDecision.choose(answer, actor: .first, cards: cards, legal: legal, using: &a)
    }
    #expect(throws: EndgameError.self) {
        try EndgameDecision.choose(answer, actor: .second, cards: EndgameTest.cards("2h 3h"), legal: legal, using: &a)
    }
}

@Test func endgameActionMappingAndFailedDrawDoesNotAdvanceRandom() throws {
    var table = try EndgameTest.table()
    let free = try #require(table.legalActions)
    let maximum = try #require(free.betRange?.upperBound)
    let initial = table
    try table.apply(.bet(10), by: table.actingSeat!)  // The following raise must total at least twice this bet.
    let facing = try #require(table.legalActions)
    table = initial
    try table.apply(.bet(maximum), by: table.actingSeat!)
    let onlyCall = try #require(table.legalActions)
    #expect(onlyCall.raiseRange == nil)
    let cases: [(EndgameAction, LegalActions, PlayerAction?)] = [
        (.fold, free, .check), (.fold, facing, .fold), (.check, free, .check), (.call, facing, .call),
        (.bet(20), free, .bet(20)), (.raise(to: 30), facing, .raise(to: 30)),
        (.bet(Int.max), free, .bet(maximum)), (.raise(to: 1), facing, .raise(to: 20)),
        (.allIn(to: maximum), free, .bet(maximum)), (.allIn(to: maximum), facing, .raise(to: maximum)),
        (.allIn(to: maximum), onlyCall, .call), (.check, facing, nil), (.call, free, nil), (.bet(20), facing, nil),
    ]
    for (input, legal, expected) in cases {
        let action = EndgameDecision.map(input, legal: legal)
        #expect(action == expected)
        if let action { #expect(legal.contains(action)) }
        #expect(try EndgameAction(token: input.token) == input)
    }
    let spot = try EndgameCodec.decodeRequest(EndgameTest.fixture("example-request"))
    let answer = try EndgameCodec.decode(EndgameTest.answer(spot, actions: "x", probabilities: "1"))
    var a = SeededGenerator(seed: EndgameTest.seed)
    var b = a
    #expect(throws: EndgameError.self) {
        try EndgameDecision.choose(
            answer, actor: .second, cards: spot.second[0].cards,
            legal: facing, using: &a)
    }
    #expect(a.next() == b.next())
}

@Test func endgameRiverNarrowingUsesCompleteTurnAndFallsBackLocally() throws {
    for line in [[PlayerAction.check, .check], [.bet(10), .call]] {
        var table = try EndgameTest.table()
        for action in line { try table.apply(action, by: table.actingSeat!) }
        try table.advance()
        let context = try table.policyContext()
        let board = context.board
        let kept = Array(HandRange.all.combinations(excluding: board).prefix(2))
        let riverHand = WeightedCombination(cards: [board.last!, kept[0].cards[0]], weight: 1)
        for turnResult in ["ok", "error", "empty"] {
            let engine = RecordingEndgame { spot in
                if spot.board.count == PokerRules.turnBoardCards {
                    if turnResult == "error" { throw EndgameError.unusableAnswer }
                    if turnResult == "empty" {
                        return EndgameTest.answer(spot, node: "chance", first: [], second: kept)
                    }
                    return EndgameTest.answer(
                        spot, node: "chance", first: kept + [riverHand], second: kept + [riverHand])
                }
                return EndgameTest.answer(spot)
            }
            let result = try EndgameTest.attempt(table, engine: engine)
            #expect(result.choice != nil && engine.requests.count == 2)
            let turn = try EndgameCodec.decodeRequest(engine.requests[0])
            let river = try EndgameCodec.decodeRequest(engine.requests[1])
            #expect(turn.line == (line[0] == .check ? [.check, .check] : [.bet(10), .call]))
            #expect(turn.pot + (line[0] == .check ? 0 : 20) == river.pot)
            #expect(turn.stack - (line[0] == .check ? 0 : 10) == river.stack)
            if turnResult == "ok" {
                #expect(river.first == EndgameDecision.includingOwnHand(context.holeCards, in: kept))
                #expect(river.second == kept)
            } else {
                #expect(
                    river.second
                        == (try EndgameTest.strong.startingHands(
                            for: context.seats[0].position,
                            board: board, preflop: nil, seed: EndgameDecision.priorSeed)))
            }
            #expect(river.first.allSatisfy { !$0.cards.contains(board.last!) })
        }
    }
}

@Test func endgameStartingHandsReusePreflopInferenceAndIgnorePrivateObservationCards() throws {
    var table = try TableEngine(
        players: (0..<TableRules.minimumSeats).map {
            TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: EndgameTest.stack)
        },
        configuration: .init(
            smallBlind: EndgameTest.smallBlind, bigBlind: EndgameTest.bigBlind, startingStack: EndgameTest.stack))
    try table.startHand(seed: EndgameTest.seed)
    let open = EndgameTest.bigBlind * 3  // Ordinary three-big-blind opening total.
    try table.apply(.raise(to: open), by: table.actingSeat!)
    let context = try table.policyContext()
    let board = EndgameTest.cards("Kc 9h 7d 4s")
    for personality in PlayerPersonality.allCases {
        let policy = RuleBasedPolicy(personality: personality, skill: .strong)
        let call = try PolicyObservation(context: context, action: .call)
        let differentPrivateCards = try PolicyObservation(
            context: context.holding(EndgameTest.cards("2s 3d")), action: .call)
        let a = try policy.startingHands(for: .bigBlind, board: board, preflop: call, seed: EndgameDecision.priorSeed)
        let b = try policy.startingHands(
            for: .bigBlind, board: board, preflop: differentPrivateCards, seed: EndgameDecision.priorSeed)
        #expect(a == b)
        #expect(a.allSatisfy { Set($0.cards).isDisjoint(with: board) })
        let raised = try policy.startingHands(
            for: .bigBlind, board: board,
            preflop: .init(context: context, action: .raise(to: open * 3)), seed: EndgameDecision.priorSeed)
        #expect(a != raised)
    }
}

@Test func endgameEvaluatesHeroSpotWithExpectedValuesAndAllowsPros() throws {
    let table = try EndgameTest.table()
    let context = try table.policyContext()
    let history = EndgameHistory(events: table.events)
    #expect(
        EndgameDecision.qualifies(
            context: context, policy: RuleBasedPolicy(personality: .bully, skill: .strong), history: history))
    #expect(
        EndgameDecision.qualifies(
            context: context, policy: RuleBasedPolicy(personality: .trapper, skill: .strong), history: history))
    #expect(
        !EndgameDecision.qualifies(
            context: context, policy: RuleBasedPolicy(personality: .bully, skill: .regular), history: history))
    // Fake solver returning explicit EVs for Hero's hand: check = 40 chips, bet 20 = 60 chips.
    let engine = RecordingEndgame { spot in
        let base = EndgameTest.answer(spot, actions: "x,b20", probabilities: "0.2/0.8")
        let evs = spot.first.map { "\($0.cards[0].description)\($0.cards[1].description):40.0/60.0" }.joined(
            separator: ";")
        return base + "ev=\(evs)\n"
    }
    let policies: [Int: RuleBasedPolicy] = [
        0: RuleBasedPolicy(personality: .solid, skill: .strong),
        5: RuleBasedPolicy(personality: .bully, skill: .strong),
    ]
    let advice = try #require(
        EndgameDecision.evaluateHeroSpot(
            engine: engine, context: context, played: .check,
            policies: policies, preflop: [:], flop: [:], history: history))
    // Choosing check (40) instead of bet 20 (60) loses 20 chips = 10.0 BB at BB=2.
    #expect(abs(advice.evLossBB - 10.0) < 0.01)
    #expect(advice.bestActionLabel == "Bet 20")
    #expect(abs(advice.bestFrequency - 0.8) < 0.01)
    #expect(abs(advice.playedFrequency - 0.2) < 0.01)
}
