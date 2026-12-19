import Foundation
@testable import PokerCore
import Testing

private let fuzzHandCount = 20_000
private let replayHandCount = 100
private let fuzzStack = 500
private let fuzzSmallBlind = 5
private let fuzzBigBlind = 10
private let fuzzStepLimit = 10_000
private let fuzzTimeLimit = Duration.seconds(45)

private func fuzzTable() throws -> TableEngine {
    try TableEngine(
        players: (0..<TableRules.trainerSeats).map {
            TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: fuzzStack)
        },
        configuration: TableConfiguration(
            smallBlind: fuzzSmallBlind, bigBlind: fuzzBigBlind,
            startingStack: fuzzStack))
}

// Uniform action-kind selection, then uniform selection of an amount from its inclusive range.
private func randomAction(_ legal: LegalActions, using rng: inout SeededGenerator) -> PlayerAction {
    var choices: [PlayerAction] = []
    if legal.canFold { choices.append(.fold) }
    if legal.canCheck { choices.append(.check) }
    if legal.callAmount != nil { choices.append(.call) }
    if let range = legal.betRange { choices.append(.bet(Int.random(in: range, using: &rng))) }
    if let range = legal.raiseRange { choices.append(.raise(to: Int.random(in: range, using: &rng))) }
    return choices[Int.random(in: choices.indices, using: &rng)]
}

@Test func twentyThousandHandsConserveChipsAndAlwaysTerminate() throws {
    var engine = try fuzzTable()
    var rng = SeededGenerator(seed: 0xCAFE_BABE)
    let initialTotal = fuzzStack * TableRules.trainerSeats
    var addedChips = 0
    var actions = 0
    let clock = ContinuousClock()
    let start = clock.now
    for hand in 0..<fuzzHandCount {
        if engine.snapshot().seats[engine.humanSeat].stack == 0 { try engine.topUpHuman() }
        try engine.startHand(using: &rng)
        addedChips += engine.events.reduce(0) { total, event in
            if case .topUp(_, let amount) = event { total + amount } else { total }
        }
        var steps = 0
        while engine.state != .complete {
            steps += 1
            try #require(steps < fuzzStepLimit, "Hand \(hand) did not terminate")
            let snapshot = engine.snapshot()
            try #require(snapshot.seats.allSatisfy { $0.stack >= 0 && $0.streetBet >= 0 })
            try #require(snapshot.seats.reduce(snapshot.potTotal) { $0 + $1.stack } == initialTotal + addedChips)
            if let actor = engine.actingSeat {
                let seat = snapshot.seats[actor]
                try #require(snapshot.actingSeat == actor && !seat.folded && !seat.isAllIn && seat.stack > 0)
                let legal = try #require(engine.legalActions)
                let action = randomAction(legal, using: &rng)
                let street = engine.state
                let historyOffset = engine.events.count
                try engine.apply(action, by: actor)
                guard
                    case .action(let loggedActor, let loggedStreet, let loggedAction, _, _) = engine.events[
                        historyOffset]
                else {
                    Issue.record("Missing action event")
                    return
                }
                try #require(loggedActor == actor && loggedStreet == street && loggedAction == action)
                actions += 1
            } else {
                try #require(engine.legalActions == nil)
                try engine.advance()
            }
        }
        let final = engine.snapshot()
        try #require(final.state == .complete && final.actingSeat == nil && final.potTotal == 0)
        try #require(final.seats.allSatisfy { $0.stack >= 0 })
        try #require(final.seats.reduce(0) { $0 + $1.stack } == initialTotal + addedChips)
    }
    let elapsed = start.duration(to: clock.now)
    print("TABLE FUZZ: \(fuzzHandCount) six-seat hands, \(actions) actions, \(elapsed), top-ups=\(addedChips)")
    #expect(elapsed < fuzzTimeLimit, "The 20,000-hand debug workload must finish well under one minute")
}

@Test func recordedSeedsAndActionsReplayOneHundredConsecutiveHands() throws {
    var original = try fuzzTable()
    var replay = try fuzzTable()
    var rng = SeededGenerator(seed: 0xDECA_FBAD)
    for _ in 0..<replayHandCount {
        if original.snapshot().seats[original.humanSeat].stack == 0 {
            try original.topUpHuman()
            try replay.topUpHuman()
        }
        try original.startHand(using: &rng)
        var steps = 0
        while original.state != .complete {
            steps += 1
            try #require(steps < fuzzStepLimit)
            if let actor = original.actingSeat, let legal = original.legalActions {
                try original.apply(randomAction(legal, using: &rng), by: actor)
            } else {
                try original.advance()
            }
        }
        let encoded = try JSONEncoder().encode(original.events)
        let history = try JSONDecoder().decode([HandEvent].self, from: encoded)
        let seed = try #require(
            history.compactMap { event -> UInt64? in
                if case .handStarted(_, _, let seed) = event { seed } else { nil }
            }.first)
        try replay.startHand(seed: seed)
        for event in history {
            guard case .action(let actor, let street, let action, _, _) = event else { continue }
            var advances = 0
            while replay.state != street {
                advances += 1
                try #require(advances <= PokerRules.riverBoardCards)
                try replay.advance()
            }
            try #require(replay.actingSeat == actor)
            try replay.apply(action, by: actor)
        }
        while replay.state != .complete { try replay.advance() }
        #expect(replay.snapshot() == original.snapshot())
        #expect(replay.events == history)
    }
}
