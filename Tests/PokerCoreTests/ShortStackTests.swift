import Foundation
@testable import PokerCore
import Testing

private let level = TournamentRules.levels[0]
/// Nine big blinds each: inside the all-in-or-fold line.
private let shortStack = 9 * level.big

/// A six-player tournament table, button on seat 0, folded round to `seat`, every stack `stack`.
private func spotEngine(stack: Int = shortStack, actor seat: Int, tournament: Bool = true) throws -> TableEngine {
    var engine = try TableEngine(
        players: (0..<TableRules.trainerSeats).map {
            TablePlayer(id: "\($0)", displayName: "Player \($0)", stack: stack)
        },
        configuration: TableConfiguration(
            smallBlind: level.small, bigBlind: level.big, startingStack: TournamentRules.startingChips),
        initialButton: 0, bustedSeats: tournament ? .out : .refill)
    try engine.startHand(seed: 1)
    while let actor = engine.actingSeat, actor != seat { try engine.apply(.fold, by: actor) }
    return engine
}

private func spot(_ context: PolicyContext, raises: Int = 0) -> CoachSpot {
    let opponents = context.seats.indices.filter { $0 != context.seat && !context.seats[$0].folded }.map {
        CoachOpponent(seat: $0, name: "Player \($0)", personality: .solid, position: context.seats[$0].position)
    }
    return CoachSpot(
        context: context, chanceToWin: nil, estimatedOpponentCount: 0, assumption: "", opponents: opponents,
        preflopRaiseCount: raises)
}

@Test func chartIsTighterEarlyAndWiderAsTheStackShrinks() {
    for bigBlinds in [4.0, 7.0, 11.0] {
        let shares = ShortStackChart.Seat.allCases.map { ShortStackChart.allInShare(seat: $0, bigBlinds: bigBlinds) }
        #expect(shares == shares.sorted(), "later seats go all in with at least as many hands")
    }
    for seat in ShortStackChart.Seat.allCases {
        #expect(
            ShortStackChart.allInShare(seat: seat, bigBlinds: 4) > ShortStackChart.allInShare(seat: seat, bigBlinds: 11)
        )
        #expect(ShortStackChart.allInShare(seat: seat, bigBlinds: ShortStackChart.allInOrFoldBigBlinds + 1) == 0)
    }
    let aces = HandClass("AA")!
    let junk = HandClass("72o")!
    for seat in ShortStackChart.Seat.allCases {
        #expect(ShortStackChart.goesAllIn(aces, seat: seat, bigBlinds: 12))
        #expect(!ShortStackChart.goesAllIn(junk, seat: seat, bigBlinds: 12))
    }
    // All in, small pairs and aces climb: they win often enough when the hand is shown down.
    #expect(ShortStackChart.percentile(HandClass("22")!) < ShortStackChart.percentile(HandClass("76s")!))
    #expect(ShortStackChart.percentile(HandClass("A5o")!) < ShortStackChart.percentile(HandClass("QTo")!))
    // Heads-up uses the widest column whatever the position name.
    #expect(ShortStackChart.Seat(position: .button, playersLeft: 2) == .headsUp)
    #expect(ShortStackChart.Seat(position: .underTheGun, playersLeft: 6) == .early)
}

@Test func callingAnAllInWidensWhenTheCallIsCheap() {
    let expensive = ShortStackChart.callShare(call: 900, chips: 1_000, allInBigBlinds: 30)
    let cheap = ShortStackChart.callShare(call: 100, chips: 1_000, allInBigBlinds: 30)
    let shortShove = ShortStackChart.callShare(call: 900, chips: 1_000, allInBigBlinds: 8)
    #expect(cheap > expensive)
    #expect(shortShove > expensive)
    #expect(expensive <= ShortStackChart.allInShare(seat: .early, bigBlinds: 12), "calling is never wider than shoving")
}

@Test func shortBotGoesAllInOrFoldsAndCashBotIsUnchanged() throws {
    let engine = try spotEngine(actor: 0)
    let context = try engine.policyContext()
    #expect(context.tournament && context.stackInBigBlinds == 9)
    let policy = RuleBasedPolicy(personality: .solid, skill: .strong)
    var random = SeededGenerator(seed: 2)
    let allIn = context.legalActions.raiseRange!.upperBound
    #expect(policy.action(in: try context.holding(try cards("Ah 5c")), using: &random) == .raise(to: allIn))
    #expect(policy.action(in: try context.holding(try cards("7h 2c")), using: &random) == .fold)
    // A cash table with the same chips never takes the chart.
    let cash = try spotEngine(actor: 0, tournament: false).policyContext()
    #expect(!cash.tournament)
    #expect(policy.shortStackAction(in: try cash.holding(try cards("Ah 5c"))) != nil)
    var first = SeededGenerator(seed: 3)
    var second = SeededGenerator(seed: 3)
    let viaDecide = policy.decide(in: try cash.holding(try cards("Ah 5c")), using: &first).action
    let viaRules = policy.ruleAction(in: try cash.holding(try cards("Ah 5c")), estimate: nil, using: &second)
    #expect(viaDecide == viaRules)
    #expect(viaDecide != .raise(to: allIn))
}

@Test func botsAndCoachShareOneChart() throws {
    // Every starting hand from the cutoff with nine big blinds: the plain-style bot goes all in exactly
    // when the coach's baseline does.
    let engine = try spotEngine(actor: 5)
    let context = try engine.policyContext()
    #expect(context.seats[5].position == .cutoff)
    let allIn = PlayerAction.raise(to: context.legalActions.raiseRange!.upperBound)
    let policy = RuleBasedPolicy(personality: .solid, skill: .strong)
    for hand in HandClass.allCases {
        let held = try context.holding(hand.combinations[0])
        let bot = policy.shortStackAction(in: held)
        let coach = CoachGrader.grade(spot: spot(held), played: .fold).baseline.best.action
        #expect((bot == allIn) == (coach == allIn), "\(hand)")
        #expect((bot == allIn) == ShortStackChart.goesAllIn(hand, seat: .cutoff, bigBlinds: 9), "\(hand)")
    }
}

@Test func botFacingAnAllInCallsOnlyWithStrongHands() throws {
    var engine = try spotEngine(stack: 600, actor: 3)
    // Under the gun goes all in for 30 big blinds; the hijack must answer.
    try engine.apply(.raise(to: engine.legalActions!.raiseRange!.upperBound), by: 3)
    let context = try engine.policyContext()
    let policy = RuleBasedPolicy(personality: .solid, skill: .strong)
    #expect(policy.shortStackAction(in: try context.holding(try cards("As Ad"))) == .call)
    #expect(policy.shortStackAction(in: try context.holding(try cards("9s 7d"))) == .fold)
}

@Test func coachGradesASmallRaiseWithAShortStackCostly() throws {
    let engine = try spotEngine(actor: 0)
    let held = try engine.policyContext().holding(try cards("Ah 5c"))
    let allIn = held.legalActions.raiseRange!.upperBound
    let small = CoachGrader.grade(spot: spot(held), played: .raise(to: level.big * 2))
    #expect(small.verdict == .costly)
    #expect(small.rule == .allInOrFold)
    #expect(small.why.contains("With 9 big blinds, a small raise commits your chips anyway; go all in or fold."))
    #expect(small.baseline.title == "Go all in")
    #expect(small.options.contains { $0.isPlayedAction && $0.tags.contains("Small raise: all in or fold") })
    #expect(CoachGrader.grade(spot: spot(held), played: .raise(to: allIn)).verdict == .wellPlayed)
    #expect(CoachGrader.grade(spot: spot(held), played: .call).verdict == .costly)
    let junk = try engine.policyContext().holding(try cards("7h 2c"))
    #expect(CoachGrader.grade(spot: spot(junk), played: .fold).verdict == .wellPlayed)
    #expect(CoachGrader.grade(spot: spot(junk), played: .raise(to: allIn)).verdict == .costly)
    // The same small raise at a cash table is judged by the ordinary chart, not this rule.
    let cash = try spotEngine(actor: 0, tournament: false).policyContext().holding(try cards("Ah 5c"))
    #expect(CoachGrader.grade(spot: spot(cash), played: .raise(to: level.big * 2)).rule != .allInOrFold)
}

@Test func coachComparesChanceWithPriceFacingAnAllIn() throws {
    var engine = try spotEngine(stack: 200, actor: 3)
    try engine.apply(.raise(to: engine.legalActions!.raiseRange!.upperBound), by: 3)
    let context = try engine.policyContext().holding(try cards("Ks Qd"))
    var facing = spot(context, raises: 1)
    facing.chanceToWin = 0.55
    let grade = CoachGrader.grade(spot: facing, played: .call)
    #expect(grade.baseline.reason.contains("price to call"))
    #expect(grade.verdict != .costly)
}

@Test func tournamentNotesLeadWithTheStackAndTheBubble() throws {
    let stack = TournamentRules.startingChips
    var engine = try TableEngine(
        players: (0..<TableRules.trainerSeats).map {
            TablePlayer(id: "\($0)", displayName: "Player \($0)", stack: [shortStack, 0, 0, stack, stack, 0][$0])
        },
        configuration: TableConfiguration(
            smallBlind: level.small, bigBlind: level.big, startingStack: TournamentRules.startingChips),
        initialButton: 0, bustedSeats: .out)
    try engine.startHand(seed: 4)
    let context = try engine.policyContext()
    #expect(context.playersLeft == 3)
    let notes = CoachNotes.make(spot: spot(context))
    #expect(notes.first == "You have 9 big blinds")
    #expect(notes.dropFirst().first == CoachNotes.bubbleNote)
    // Deep stacks and cash tables get no stack note.
    let deep = try spotEngine(stack: stack, actor: 0).policyContext()
    #expect(CoachNotes.make(spot: spot(deep)).first != "You have 75 big blinds")
    let cash = try spotEngine(actor: 0, tournament: false).policyContext()
    #expect(!CoachNotes.make(spot: spot(cash)).contains { $0.hasPrefix("You have") })
}

@Test func readCountsPositionsAmongTheSeatsDealtIn() {
    // Three players left: you (seat 0) on the big blind, seat 3 the button, seat 4 the small blind.
    let hand = PlayerRead.Hand(
        seat: 0, position: .bigBlind, seatCount: TableRules.trainerSeats, actions: [], seatsIn: [0, 3, 4])
    #expect(hand.position(of: 3) == .button)
    #expect(hand.position(of: 4) == .smallBlind)
}
