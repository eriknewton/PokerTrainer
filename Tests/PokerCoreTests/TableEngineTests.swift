import Foundation
@testable import PokerCore
import Testing

private let testBigBlind = 10
private let testSmallBlind = 5
private let testStartingStack = 1_000
private let maximumHandSteps = 10_000

private func table(
    _ stacks: [Int] = Array(repeating: testStartingStack, count: TableRules.trainerSeats),
    button: Int = 0, small: Int = testSmallBlind, big: Int = testBigBlind
) throws -> TableEngine {
    try TableEngine(
        players: stacks.enumerated().map {
            TablePlayer(id: "player-\($0.offset)", displayName: "Player \($0.offset)", stack: $0.element)
        }, configuration: TableConfiguration(smallBlind: small, bigBlind: big, startingStack: testStartingStack),
        initialButton: button)
}

private func act(_ engine: inout TableEngine, _ action: PlayerAction, _ seat: Int) throws {
    #expect(engine.actingSeat == seat)
    try engine.apply(action, by: seat)
}

private func finishPassively(_ engine: inout TableEngine) throws {
    var steps = 0
    while engine.state != .complete {
        steps += 1
        try #require(steps < maximumHandSteps)
        if let actor = engine.actingSeat, let legal = engine.legalActions {
            try engine.apply(legal.canCheck ? .check : .call, by: actor)
        } else {
            try engine.advance()
        }
    }
}

@Test func positionsAndBlindRotationOverTwelveHands() throws {
    var engine = try table()
    let expected: [Position] = [.button, .smallBlind, .bigBlind, .underTheGun, .hijack, .cutoff]
    #expect(expected.map(\.rawValue) == ["Button", "Small blind", "Big blind", "Under the gun", "Hijack", "Cutoff"])
    let rotationHands = 12
    for hand in 0..<rotationHands {
        try engine.startHand(seed: UInt64(hand))
        let button = hand % TableRules.trainerSeats
        #expect(engine.button == button)
        let snapshot = engine.snapshot()
        for offset in expected.indices {
            #expect(snapshot.seats[(button + offset) % expected.count].position == expected[offset])
        }
        #expect(
            engine.events.contains(
                .blindPosted(
                    seat: (button + 1) % expected.count,
                    position: .smallBlind, amount: testSmallBlind)))
        #expect(
            engine.events.contains(
                .blindPosted(
                    seat: (button + 2) % expected.count,
                    position: .bigBlind, amount: testBigBlind)))
        while engine.state != .complete {
            try engine.apply(.fold, by: #require(engine.actingSeat))
        }
    }
}

@Test func supportedTableSizesAndHeadsUpOrder() throws {
    for count in TableRules.minimumSeats...TableRules.maximumSeats {
        var engine = try table(Array(repeating: testStartingStack, count: count))
        try engine.startHand(seed: 1)
        #expect(Set(engine.snapshot().seats.map(\.position)).count == count)
        let expectedFirst = count == TableRules.minimumSeats ? 0 : 3 % count
        #expect(engine.actingSeat == expectedFirst)
        try finishPassively(&engine)
    }
    var headsUp = try table([testStartingStack, testStartingStack])
    try headsUp.startHand(seed: 2)
    #expect(headsUp.events.contains(.blindPosted(seat: 0, position: .smallBlind, amount: testSmallBlind)))
    #expect(headsUp.events.contains(.blindPosted(seat: 1, position: .bigBlind, amount: testBigBlind)))
    try act(&headsUp, .call, 0)
    #expect(headsUp.legalActions?.canCheck == true)
    try act(&headsUp, .check, 1)
    #expect(headsUp.actingSeat == nil)
    try headsUp.advance()
    #expect(headsUp.state == .flop)
    #expect(headsUp.actingSeat == 1)
}

@Test func bigBlindOptionAndMinimumRaises() throws {
    var engine = try table()
    try engine.startHand(seed: 3)
    #expect(engine.legalActions?.raiseRange == 20...testStartingStack)
    for seat in [3, 4, 5, 0, 1] { try act(&engine, .call, seat) }
    #expect(engine.state == .preflop)
    #expect(engine.legalActions?.canCheck == true)
    #expect(engine.legalActions?.callAmount == nil)
    #expect(engine.legalActions?.betRange == nil)
    try act(&engine, .raise(to: 30), 2)
    #expect(engine.legalActions?.raiseRange?.lowerBound == 50)
    try act(&engine, .raise(to: 80), 3)
    #expect(engine.legalActions?.raiseRange?.lowerBound == 130)
    try finishPassively(&engine)
    #expect(engine.state == .complete)
}

@Test(arguments: [false, true]) func shortAndFullAllInReopening(full: Bool) throws {
    let allIn = full ? 60 : 40
    var engine = try table([
        testStartingStack, testStartingStack, testStartingStack, testStartingStack,
        allIn, testStartingStack,
    ])
    try engine.startHand(seed: 4)
    try act(&engine, .raise(to: 30), 3)
    try act(&engine, .raise(to: allIn), 4)
    let nextMinimum = full ? 90 : 60
    #expect(engine.legalActions?.raiseRange?.lowerBound == nextMinimum)
    for seat in [5, 0, 1, 2] { try act(&engine, .call, seat) }
    #expect(engine.actingSeat == 3)
    #expect(engine.legalActions?.callAmount == allIn - 30)
    #expect((engine.legalActions?.raiseRange != nil) == full)
    if !full {
        let before = engine.snapshot(for: 3)
        let events = engine.events
        #expect(throws: TableError.illegalAction) { try engine.apply(.raise(to: 100), by: 3) }
        #expect(engine.snapshot(for: 3) == before)
        #expect(engine.events == events)
    }
    try finishPassively(&engine)
}

@Test func cumulativeShortRaisesReopenOnlyForPlayersFacingAFullRaise() throws {
    var engine = try table([testStartingStack, testStartingStack, testStartingStack, testStartingStack, 40, 50])
    try engine.startHand(seed: 5)
    try act(&engine, .raise(to: 30), 3)
    try act(&engine, .raise(to: 40), 4)
    try act(&engine, .raise(to: 50), 5)
    for seat in [0, 1, 2] { try act(&engine, .call, seat) }
    #expect(engine.legalActions?.raiseRange?.lowerBound == 70)
    try act(&engine, .raise(to: 70), 3)
    #expect(engine.legalActions?.raiseRange?.lowerBound == 90)
    try finishPassively(&engine)
}

@Test func shortOpeningAllInAndPriorChecker() throws {
    var engine = try table([testStartingStack, testStartingStack, 15])
    try engine.startHand(seed: 6)
    try act(&engine, .call, 0)
    try act(&engine, .call, 1)
    try act(&engine, .check, 2)
    try engine.advance()
    #expect(engine.legalActions?.betRange?.lowerBound == testBigBlind)
    try act(&engine, .check, 1)
    #expect(engine.legalActions?.betRange == 5...5)
    try act(&engine, .bet(5), 2)
    #expect(engine.legalActions?.raiseRange?.lowerBound == 15)
    try act(&engine, .call, 0)
    #expect(engine.legalActions?.raiseRange == nil)
    try finishPassively(&engine)
}

@Test func shortBlindsAndNoMeaninglessBettingAgainstAllIns() throws {
    var engine = try table([testStartingStack, 3, 7])
    try engine.startHand(seed: 7)
    #expect(engine.legalActions?.callAmount == 7)
    #expect(engine.legalActions?.raiseRange == nil)
    #expect(engine.snapshot().seats[1].isAllIn)
    #expect(engine.snapshot().seats[2].isAllIn)
    try act(&engine, .call, 0)
    #expect(engine.actingSeat == nil)
    for street in [HandState.flop, .turn, .river, .showdown, .complete] {
        try engine.advance()
        #expect(engine.state == street)
        #expect(engine.actingSeat == nil)
    }
    var multiway = try table([testStartingStack, testStartingStack, 7])
    try multiway.startHand(seed: 8)
    #expect(multiway.legalActions?.callAmount == testBigBlind)
    #expect(multiway.legalActions?.raiseRange?.lowerBound == 20)
}

@Test func walkAndUncalledBetReturnWithoutShowingCards() throws {
    var engine = try table()
    try engine.startHand(seed: 9)
    for seat in [3, 4, 5, 0, 1] { try act(&engine, .fold, seat) }
    #expect(engine.state == .complete)
    #expect(engine.snapshot().seats[2].stack == testStartingStack + testSmallBlind)
    #expect(engine.events.contains(.uncalledBetReturned(seat: 2, amount: testBigBlind - testSmallBlind)))
    #expect(engine.pots == [Pot(amount: testSmallBlind * TableRules.minimumSeats, eligibleSeats: [2])])
    #expect(engine.snapshot().seats.allSatisfy { $0.holeCards.isEmpty })
    #expect(engine.board.isEmpty)
    #expect(!engine.events.contains { if case .showdownHand = $0 { true } else { false } })
}

private func sidePotHand(seed: UInt64) throws -> TableEngine {
    // Fourth player commits 200 then folds facing the deep player's short all-in raise to 300.
    var engine = try table([50, 120, 300, 500])
    try engine.startHand(seed: seed)
    try act(&engine, .raise(to: 200), 3)
    try act(&engine, .call, 0)
    try act(&engine, .call, 1)
    try act(&engine, .raise(to: 300), 2)
    try act(&engine, .fold, 3)
    try engine.advance()
    #expect(engine.events.contains(.uncalledBetReturned(seat: 2, amount: 100)))
    #expect(
        engine.pots == [
            Pot(amount: 200, eligibleSeats: [0, 1, 2]),
            Pot(amount: 210, eligibleSeats: [1, 2]), Pot(amount: 160, eligibleSeats: [2]),
        ])
    while engine.state != .showdown { try engine.advance() }
    return engine
}

@Test func sidePotAwardsForShortMiddleAndTiedWinners() throws {
    // Fixed shuffled-deck fixtures: shortest wins, middle wins, shortest and middle tie.
    let fixtures: [(seed: UInt64, stacks: [Int])] = [
        (9, [200, 210, 260, 300]), (1, [0, 410, 260, 300]), (170, [100, 310, 260, 300]),
    ]
    for fixture in fixtures {
        var engine = try sidePotHand(seed: fixture.seed)
        let snapshot = engine.snapshot()
        let values = try snapshot.seats.prefix(3).map { try HandEvaluator.evaluate($0.holeCards + snapshot.board) }
        switch fixture.seed {
        case 9: #expect(values[0] > values[1] && values[1] > values[2])
        case 1: #expect(values[1] > values[0] && values[1] > values[2])
        default: #expect(values[0] == values[1] && values[0] > values[2])
        }
        try engine.advance()
        #expect(engine.snapshot().seats.map(\.stack) == fixture.stacks)
        #expect(engine.snapshot().potTotal == 0)
    }
}

@Test func foldedContributionLayersMergeAndUncalledAllInIsRefunded() throws {
    var engine = try table([50, 120, 300, 500])
    try engine.startHand(seed: 10)
    try act(&engine, .raise(to: 40), 3)
    try act(&engine, .raise(to: 50), 0)
    try act(&engine, .raise(to: 120), 1)
    try act(&engine, .raise(to: 300), 2)
    try act(&engine, .fold, 3)
    try engine.advance()
    #expect(engine.events.contains(.uncalledBetReturned(seat: 2, amount: 180)))
    #expect(engine.snapshot().seats[2].streetBet == 0)
    #expect(!engine.snapshot().seats[2].isAllIn)
    #expect(engine.pots == [Pot(amount: 190, eligibleSeats: [0, 1, 2]), Pot(amount: 140, eligibleSeats: [1, 2])])
    try finishPassively(&engine)
}

@Test func oddChipGoesToFirstTiedWinnerLeftOfButton() throws {
    // Three players contribute an odd amount; seat 2 folds on the flop. Seats 0 and 1 tie.
    let oddBlind = 5
    var engine = try table([100, 100, 100], small: 2, big: oddBlind)
    try engine.startHand(seed: 30)
    for seat in [0, 1] { try act(&engine, .call, seat) }
    try act(&engine, .check, 2)
    try engine.advance()
    try act(&engine, .check, 1)
    try act(&engine, .fold, 2)
    try act(&engine, .check, 0)
    while engine.state != .showdown {
        if let actor = engine.actingSeat { try engine.apply(.check, by: actor) } else { try engine.advance() }
    }
    let snap = engine.snapshot()
    #expect(
        try HandEvaluator.evaluate(snap.seats[0].holeCards + snap.board)
            == HandEvaluator.evaluate(snap.seats[1].holeCards + snap.board))
    try engine.advance()
    #expect(engine.snapshot().seats.map(\.stack) == [102, 103, 95])
    #expect(engine.events.contains(.potAwarded(pot: Pot(amount: 15, eligibleSeats: [0, 1]), seat: 1, amount: 8)))
}

@Test func illegalActionsAreAtomicIncludingHistoryAndPrivateCards() throws {
    var engine = try table()
    try engine.startHand(seed: 11)
    let before = engine.snapshot(for: 3)
    let history = engine.events
    let illegal: [PlayerAction] = [
        .check, .bet(20), .raise(to: -1), .raise(to: 0), .raise(to: 19),
        .raise(to: testStartingStack + 1), .raise(to: Int.max),
    ]
    for action in illegal {
        #expect(throws: TableError.illegalAction) { try engine.apply(action, by: 3) }
        #expect(engine.snapshot(for: 3) == before)
        #expect(engine.events == history)
    }
    #expect(throws: TableError.notPlayersTurn) { try engine.apply(.call, by: 4) }
    #expect(throws: TableError.invalidSeat) { try engine.apply(.fold, by: -1) }
    #expect(throws: TableError.actionRequired) { try engine.advance() }
    #expect(throws: TableError.handInProgress) { try engine.startHand(seed: 12) }
    #expect(throws: TableError.handInProgress) { try engine.topUpHuman() }
    #expect(engine.snapshot(for: 3) == before)
    #expect(engine.events == history)
    var control = try table()
    try control.startHand(seed: 11)
    try finishPassively(&engine)
    try finishPassively(&control)
    #expect(engine.events == control.events)
}

@Test func snapshotPrivacyAndCodableHistory() throws {
    var engine = try table()
    try engine.startHand(seed: 12)
    #expect(engine.snapshot().seats.allSatisfy { $0.holeCards.isEmpty })
    for viewer in 0..<TableRules.trainerSeats {
        #expect(
            engine.snapshot(for: viewer).seats.enumerated().allSatisfy {
                $0.element.holeCards.count == ($0.offset == viewer ? PokerRules.holeCards : 0)
            })
    }
    try act(&engine, .fold, 3)
    while engine.state != .showdown {
        if let actor = engine.actingSeat {
            try engine.apply(engine.legalActions?.canCheck == true ? .check : .call, by: actor)
        } else {
            try engine.advance()
        }
    }
    #expect(engine.snapshot().seats[3].holeCards.isEmpty)
    #expect(
        engine.snapshot().seats.enumerated().allSatisfy {
            $0.element.holeCards.count == ($0.offset == 3 ? 0 : PokerRules.holeCards)
        })
    try engine.advance()
    let data = try JSONEncoder().encode(engine.events)
    #expect(try JSONDecoder().decode([HandEvent].self, from: data) == engine.events)
    #expect(throws: (any Error).self) {
        try JSONDecoder().decode(Card.self, from: Data("{\"rank\":99,\"suit\":0}".utf8))
    }
}

@Test func humanRefillsOnlyOnRequestAndOpponentRefillsAreLogged() throws {
    var engine = try table([0, 0, testStartingStack])
    #expect(throws: TableError.humanNeedsTopUp) { try engine.startHand(seed: 13) }
    #expect(engine.events.isEmpty)
    #expect(try engine.topUpHuman() == testStartingStack)
    try engine.startHand(seed: 13)
    #expect(
        engine.events.prefix(2) == [
            .topUp(seat: 0, amount: testStartingStack),
            .topUp(seat: 1, amount: testStartingStack),
        ])
    try finishPassively(&engine)
    #expect(engine.snapshot().seats.reduce(0) { $0 + $1.stack } == testStartingStack * 3)
}

@Test func invalidSetupAndIntegerOverflowAreRejected() throws {
    for count in [1, 10] {
        #expect(throws: TableError.invalidPlayers) { try table(Array(repeating: 100, count: count)) }
    }
    #expect(throws: TableError.invalidConfiguration) { try table([100, 100], small: 0) }
    #expect(throws: TableError.invalidConfiguration) { try table([100, 100], small: 20, big: 10) }
    #expect(throws: TableError.invalidPlayers) { try table([-1, 100]) }
    #expect(throws: TableError.invalidSeat) { try table([100, 100], button: 2) }
    #expect(throws: TableError.chipOverflow) { try table([Int.max, 1]) }
    var engine = try table([Int.max, 0])
    #expect(throws: TableError.chipOverflow) { try engine.startHand(seed: 14) }
    #expect(engine.events.isEmpty)
    #expect(engine.handNumber == 0)
    var idle = try table()
    #expect(throws: TableError.handNotStarted) { try idle.advance() }
}

@Test func cumulativeReopeningIsMeasuredSeparatelyForEachPlayer() throws {
    var engine = try table([50, testStartingStack, testStartingStack, testStartingStack, 40, testStartingStack])
    try engine.startHand(seed: 15)
    try act(&engine, .raise(to: 30), 3)
    try act(&engine, .raise(to: 40), 4)
    try act(&engine, .call, 5)
    try act(&engine, .raise(to: 50), 0)
    try act(&engine, .call, 1)
    try act(&engine, .call, 2)
    #expect(engine.legalActions?.raiseRange?.lowerBound == 70)
    try act(&engine, .call, 3)
    #expect(engine.actingSeat == 5)
    #expect(engine.legalActions?.callAmount == 10)
    #expect(engine.legalActions?.raiseRange == nil)
    try finishPassively(&engine)
}

@Test func failedStartDoesNotConsumeInjectedRandomness() throws {
    var engine = try table([0, testStartingStack])
    var rng = SeededGenerator(seed: 16)
    var untouched = rng
    #expect(throws: TableError.humanNeedsTopUp) { try engine.startHand(using: &rng) }
    #expect(rng.next() == untouched.next())
}

@Test func streetTransitionsDealUniqueCardsAndResetBets() throws {
    var engine = try table()
    try engine.startHand(seed: 17)
    let expectedCounts: [(HandState, Int)] = [
        (.preflop, PokerRules.preflopBoardCards),
        (.flop, PokerRules.flopBoardCards), (.turn, PokerRules.turnBoardCards), (.river, PokerRules.riverBoardCards),
    ]
    for (state, count) in expectedCounts {
        #expect(engine.state == state)
        #expect(engine.board.count == count)
        if state != .preflop {
            #expect(engine.snapshot().seats.allSatisfy { $0.streetBet == 0 })
            #expect(engine.legalActions?.betRange?.lowerBound == testBigBlind)
            #expect(engine.actingSeat == 1)
        }
        while let actor = engine.actingSeat {
            try engine.apply(engine.legalActions?.canCheck == true ? .check : .call, by: actor)
        }
        try engine.advance()
    }
    #expect(engine.state == .showdown)
    let allCards = engine.snapshot().seats.flatMap(\.holeCards) + engine.board
    #expect(Set(allCards).count == TableRules.trainerSeats * PokerRules.holeCards + PokerRules.riverBoardCards)
    try engine.advance()
    #expect(throws: TableError.cannotAdvance) { try engine.advance() }
}

@Test func exactLegalAmountsRejectIncompleteAndExcessOpeningBets() throws {
    var engine = try table([testStartingStack, testStartingStack])
    try engine.startHand(seed: 18)
    try act(&engine, .call, 0)
    try act(&engine, .check, 1)
    try engine.advance()
    let before = engine.snapshot(for: 1)
    let history = engine.events
    for action in [
        PlayerAction.bet(0), .bet(-1), .bet(testBigBlind - 1), .bet(testStartingStack),
        .raise(to: 20), .call,
    ] {
        #expect(throws: TableError.illegalAction) { try engine.apply(action, by: 1) }
        #expect(engine.snapshot(for: 1) == before)
        #expect(engine.events == history)
    }
    try act(&engine, .bet(testBigBlind), 1)
    #expect(engine.legalActions?.callAmount == testBigBlind)
    #expect(engine.legalActions?.raiseRange?.lowerBound == testBigBlind * TableRules.minimumSeats)
}
