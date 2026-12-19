import Foundation
@testable import PokerCore
import Testing

private let level = TournamentRules.levels[0]
private let maximumHandSteps = 10_000

private func tournament(_ stacks: [Int], button: Int = 0) throws -> TableEngine {
    try TableEngine(
        players: stacks.enumerated().map {
            TablePlayer(id: "player-\($0.offset)", displayName: "Player \($0.offset)", stack: $0.element)
        },
        configuration: TableConfiguration(
            smallBlind: level.small, bigBlind: level.big, startingStack: TournamentRules.startingChips),
        initialButton: button, bustedSeats: .out)
}

private func foldAround(_ engine: inout TableEngine) throws {
    var steps = 0
    while engine.state != .complete {
        steps += 1
        try #require(steps < maximumHandSteps)
        if let actor = engine.actingSeat, let legal = engine.legalActions {
            try engine.apply(legal.canCheck ? .check : .fold, by: actor)
        } else {
            try engine.advance()
        }
    }
}

private func blinds(_ engine: TableEngine) -> [(seat: Int, position: Position, amount: Int)] {
    engine.events.compactMap {
        if case .blindPosted(let seat, let position, let amount) = $0 { return (seat, position, amount) }
        return nil
    }
}

@Test func bustedSeatIsSkippedForCardsBlindsAndTurns() throws {
    let stack = TournamentRules.startingChips
    // Seat 2 is out before the first deal: no cards, no blind, never asked to act.
    var engine = try tournament([stack, stack, 0, stack, stack, stack], button: 0)
    try engine.startHand(seed: 1)
    let snapshot = engine.snapshot(for: 2)
    #expect(snapshot.seats[2].isOut && snapshot.seats[2].folded && snapshot.seats[2].holeCards.isEmpty)
    #expect(!engine.events.contains { if case .holeCardsDealt(2, _) = $0 { return true } else { return false } })
    // The small blind is seat 1, and the big blind skips seat 2 to seat 3.
    #expect(blinds(engine).map(\.seat) == [1, 3])
    // Positions are counted among the five players left.
    let positions = engine.snapshot().seats.enumerated().filter { !$0.element.isOut }.map(\.element.position)
    #expect(Set(positions) == Set(Position.ordered(count: 5)))
    #expect(engine.snapshot().seats[3].position == .bigBlind)
    var asked = Set<Int>()
    while engine.state != .complete {
        if let actor = engine.actingSeat, let legal = engine.legalActions {
            asked.insert(actor)
            try engine.apply(legal.canCheck ? .check : .call, by: actor)
        } else {
            try engine.advance()
        }
    }
    #expect(!asked.contains(2))
    #expect(engine.snapshot().seats[2].stack == 0)
}

@Test func playerWhoLosesLastChipIsOutAfterTheHandAndNeverRefilled() throws {
    let stack = TournamentRules.startingChips
    // Seat 2 has only the big blind; it posts it all in for its last chips.
    var engine = try tournament([stack, stack, level.big, stack, stack, stack], button: 0)
    try engine.startHand(seed: 3)
    #expect(blinds(engine).last?.amount == level.big)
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
    let busted = engine.snapshot().seats[2].stack == 0
    #expect(engine.snapshot().seats[2].isOut == busted)
    try engine.startHand(seed: 4)
    #expect(!engine.events.contains { if case .topUp = $0 { return true } else { return false } })
    #expect(engine.snapshot().seats[2].isOut == busted)
    #expect(throws: TableError.noTopUps) { try foldAroundThenTopUp(&engine) }
}

private func foldAroundThenTopUp(_ engine: inout TableEngine) throws {
    try foldAround(&engine)
    try engine.topUpHuman()
}

@Test func buttonMovesToTheNextSeatStillPlaying() throws {
    let stack = TournamentRules.startingChips
    var engine = try tournament([stack, 0, 0, stack, stack, stack], button: 0)
    try engine.startHand(seed: 5)
    #expect(engine.button == 0)
    // Seats 1 and 2 are out, so the blinds are seats 3 and 4.
    #expect(blinds(engine).map(\.seat) == [3, 4])
    try foldAround(&engine)
    try engine.startHand(seed: 6)
    #expect(engine.button == 3)
    try foldAround(&engine)
    try engine.startHand(seed: 7)
    #expect(engine.button == 4)
    try foldAround(&engine)
    try engine.startHand(seed: 8)
    #expect(engine.button == 5)
    try foldAround(&engine)
    try engine.startHand(seed: 9)
    #expect(engine.button == 0)
}

@Test func firstButtonOnAnOutSeatMovesToTheNextPlayer() throws {
    let stack = TournamentRules.startingChips
    var engine = try tournament([stack, 0, stack, stack], button: 1)
    try engine.startHand(seed: 10)
    #expect(engine.button == 2)
}

@Test func headsUpButtonPostsSmallBlindActsFirstBeforeTheFlopAndLastAfter() throws {
    let stack = TournamentRules.startingChips
    var engine = try tournament([stack, 0, 0, 0, stack, 0], button: 4)
    try engine.startHand(seed: 11)
    #expect(blinds(engine).map(\.seat) == [4, 0])
    #expect(blinds(engine).map(\.position) == [.smallBlind, .bigBlind])
    #expect(engine.snapshot().seats[4].position == .button)
    #expect(engine.snapshot().seats[0].position == .bigBlind)
    // Before the flop the button (small blind) acts first.
    #expect(engine.actingSeat == 4)
    try engine.apply(.call, by: 4)
    #expect(engine.actingSeat == 0)
    try engine.apply(.check, by: 0)
    try engine.advance()
    #expect(engine.state == .flop)
    // After the flop the big blind acts first and the button last.
    #expect(engine.actingSeat == 0)
    try engine.apply(.check, by: 0)
    #expect(engine.actingSeat == 4)
}

@Test func blindsChangeOnlyBetweenHands() throws {
    let stack = TournamentRules.startingChips
    var engine = try tournament(Array(repeating: stack, count: TableRules.trainerSeats))
    try engine.startHand(seed: 12)
    let next = TournamentRules.levels[1]
    #expect(throws: TableError.handInProgress) { try engine.setBlinds(small: next.small, big: next.big) }
    try foldAround(&engine)
    #expect(throws: TableError.invalidConfiguration) { try engine.setBlinds(small: next.big, big: next.small) }
    try engine.setBlinds(small: next.small, big: next.big)
    try engine.startHand(seed: 13)
    #expect(blinds(engine).map(\.amount) == [next.small, next.big])
    #expect(engine.legalActions?.raiseRange?.lowerBound == next.big * 2)
    #expect(try engine.policyContext().bigBlind == next.big)
    #expect(try engine.policyContext().tournament)
}

@Test func shortStackPostsAPartialBlindAllInForLess() throws {
    let stack = TournamentRules.startingChips
    let short = level.big / 2 - 1
    // Seat 2 is the big blind with fewer chips than the big blind.
    var engine = try tournament([stack, stack, short, stack, stack, stack], button: 0)
    try engine.startHand(seed: 14)
    #expect(blinds(engine).map(\.amount) == [level.small, short])
    #expect(engine.snapshot().seats[2].isAllIn)
    // Everyone else still faces the full big blind.
    #expect(engine.legalActions?.callAmount == level.big)
    try engine.apply(.call, by: 3)
    for seat in [4, 5, 0] { try engine.apply(.fold, by: seat) }
    try engine.apply(.fold, by: 1)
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
    // The short stack can win at most its own blind from each player: its main pot.
    let awarded = engine.events.compactMap { event -> Pot? in
        if case .potAwarded(let pot, _, _) = event { return pot }
        return nil
    }
    #expect(awarded.first?.eligibleSeats.contains(2) == true)
    #expect(awarded.first?.amount == short * 3)
    #expect(engine.snapshot().seats.reduce(0) { $0 + $1.stack } == stack * 5 + short)
}

@Test func tournamentEndsWithOnePlayerLeft() throws {
    let stack = TournamentRules.startingChips
    var engine = try tournament([stack, 0, 0, 0, 0, 0])
    #expect(throws: TableError.notEnoughPlayers) { try engine.startHand(seed: 15) }
}

@Test func cashTableStillRefillsAndIgnoresOutRules() throws {
    var engine = try TableEngine(
        players: (0..<3).map { TablePlayer(id: "\($0)", displayName: "\($0)", stack: $0 == 1 ? 0 : 100) },
        configuration: TableConfiguration(smallBlind: 1, bigBlind: 2, startingStack: 100))
    try engine.startHand(seed: 16)
    #expect(engine.events.first == .topUp(seat: 1, amount: 100))
    #expect(engine.snapshot().seats.allSatisfy { !$0.isOut })
    #expect(try !engine.policyContext().tournament)
}

@Test func tournamentScheduleAndPayouts() {
    #expect(TournamentRules.level(forHand: 1) == .init(small: 10, big: 20))
    #expect(TournamentRules.level(forHand: TournamentRules.handsPerLevel) == .init(small: 10, big: 20))
    #expect(TournamentRules.level(forHand: TournamentRules.handsPerLevel + 1) == .init(small: 15, big: 30))
    #expect(TournamentRules.level(forHand: 21) == .init(small: 25, big: 50))
    #expect(TournamentRules.level(forHand: 10_000) == .init(small: 1_000, big: 2_000))
    #expect(TournamentRules.handsUntilNextLevel(afterHand: 1) == 9)
    #expect(TournamentRules.handsUntilNextLevel(afterHand: 10) == 0)
    #expect(TournamentRules.handsUntilNextLevel(afterHand: 10_000) == nil)
    #expect(TournamentRules.payout(forPlace: 1) == 0.65)
    #expect(TournamentRules.payout(forPlace: 2) == 0.35)
    #expect(TournamentRules.payout(forPlace: 3) == nil)
    #expect(TournamentRules.payouts.reduce(0, +) == 1)
    #expect(TournamentRules.isBubble(playersLeft: 3) && !TournamentRules.isBubble(playersLeft: 4))
    #expect(TournamentRules.handsUntilNextLevel(afterHand: 0) == TournamentRules.handsPerLevel)
    #expect(TournamentRules.handsUntilNextLevel(afterHand: -5) == TournamentRules.handsPerLevel)
    #expect(Position.ordered(count: 0).isEmpty)
    #expect(Position.ordered(count: 1) == [.button])
}

@Test func deadButtonPreventsDoubleBigBlindWhenButtonBustsThreeHanded() throws {
    let stack = TournamentRules.startingChips
    // 3-handed: Seat 1 = BTN (short, busts), Seat 2 = SB, Seat 0 = BB (human).
    var busted = false
    for seed: UInt64 in 1...50 where !busted {
        var trial = try tournament([stack, level.big, stack, 0, 0, 0], button: 1)
        try trial.startHand(seed: seed)
        #expect(blinds(trial).map(\.seat) == [2, 0])
        while trial.state != .complete {
            if let actor = trial.actingSeat, let legal = trial.legalActions {
                try trial.apply(legal.canCheck ? .check : .call, by: actor)
            } else {
                try trial.advance()
            }
        }
        if trial.snapshot().seats[1].stack == 0 {
            // Next hand is heads-up between Seat 0 and Seat 2; Seat 0 posted BB last hand,
            // so Seat 0 MUST become BTN/SB and Seat 2 must post BB (never double BB).
            try trial.startHand(seed: seed + 100)
            let nextBlinds = blinds(trial)
            #expect(nextBlinds.map(\.seat) == [0, 2], "Seat 0 posted BB last hand so Seat 2 must post BB now")
            busted = true
        }
    }
    #expect(busted)
}

@Test func eliminatedTournamentHumanThrowsNotEnoughPlayersInsteadOfTopUp() throws {
    var engine = try tournament([0, TournamentRules.startingChips, TournamentRules.startingChips, 0, 0, 0])
    #expect(throws: TableError.notEnoughPlayers) { try engine.startHand(seed: 1) }
}
