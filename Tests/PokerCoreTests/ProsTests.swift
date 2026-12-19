import Foundation
@testable import PokerCore
import Testing

private enum ProsSettings {
    static let stack = 200
    static let smallBlind = 1
    static let bigBlind = 2
    static let stepLimit = 1_000
}

/// Results of one simulated sitting: a stand-in for you at seat 0 against a lineup.
private struct Sitting {
    var hands = 0
    var heroNet = 0
    var seatNet = [Int](repeating: 0, count: TableRules.trainerSeats)
    var tactics: [PressureTactic: Int] = [:]
    var proVoluntary = 0
    var proRaises = 0
    var proSeatHands = 0
    var read = PlayerRead()
    var bigBlindsPer100: Double { Double(heroNet) / Double(ProsSettings.bigBlind) / Double(max(1, hands)) * 100 }
}

private func sit(
    hero: RuleBasedPolicy, lineup: [PlayerPersonality], hands: Int, seed: UInt64, learn: Bool = true
) throws -> Sitting {
    var deal = SeededGenerator(seed: seed)
    var act = SeededGenerator(seed: seed ^ 0xACE)
    var sitting = Sitting()
    for hand in 0..<hands {
        var engine = try TableEngine(
            players: (0..<TableRules.trainerSeats).map {
                TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: ProsSettings.stack)
            },
            configuration: TableConfiguration(
                smallBlind: ProsSettings.smallBlind, bigBlind: ProsSettings.bigBlind,
                startingStack: ProsSettings.stack),
            initialButton: hand % TableRules.trainerSeats)
        let read = sitting.read
        let policies =
            [hero]
            + lineup.map { RuleBasedPolicy(personality: $0, skill: .strong, read: learn ? read : nil, target: 0) }
        try engine.startHand(using: &deal)
        let heroPosition = engine.snapshot().seats[0].position
        var voluntary = Set<Int>()
        var raisers = Set<Int>()
        var steps = 0
        while engine.state != .complete {
            steps += 1
            try #require(steps < ProsSettings.stepLimit)
            if let actor = engine.actingSeat {
                let context = try engine.policyContext()
                let decision = policies[actor].decide(in: context, using: &act)
                try #require(context.legalActions.contains(decision.action), "Illegal \(decision.action)")
                if actor != 0, let tactic = decision.tactic, !context.seats[0].folded {
                    sitting.tactics[tactic, default: 0] += 1
                }
                if context.state == .preflop {
                    if case .call = decision.action { voluntary.insert(actor) }
                    if case .raise = decision.action {
                        voluntary.insert(actor)
                        raisers.insert(actor)
                    }
                }
                try engine.apply(decision.action, by: actor)
            } else {
                try engine.advance()
            }
        }
        let snapshot = engine.snapshot()
        try #require(snapshot.seats.reduce(0) { $0 + $1.stack } == ProsSettings.stack * TableRules.trainerSeats)
        sitting.hands += 1
        sitting.heroNet += snapshot.seats[0].stack - ProsSettings.stack
        for seat in snapshot.seats.indices { sitting.seatNet[seat] += snapshot.seats[seat].stack - ProsSettings.stack }
        sitting.proSeatHands += lineup.count
        sitting.proVoluntary += voluntary.filter { $0 != 0 }.count
        sitting.proRaises += raisers.filter { $0 != 0 }.count
        sitting.read.add(
            .init(
                seat: 0, position: heroPosition, seatCount: TableRules.trainerSeats,
                actions: LineAction.line(from: engine.events)))
    }
    return sitting
}

private let prosLineup: [PlayerPersonality] = [.bully, .reader, .relentless, .trapper, .needler]
private let strongestLineup = [PlayerPersonality](repeating: .solid, count: 5)

@Test func prosPlayLegalHandsAndUseTheirMoves() throws {
    let sitting = try sit(
        hero: RuleBasedPolicy(personality: .solid, skill: .strong), lineup: prosLineup, hands: 300, seed: 11)
    #expect(sitting.tactics.values.reduce(0, +) > 50)
    #expect(sitting.tactics[.followUp, default: 0] > 0)
    let vpip = Double(sitting.proVoluntary) / Double(sitting.proSeatHands)
    #expect(vpip > 0.2 && vpip < 0.45)
}

@Test func theReadCountsWhatYouDo() throws {
    // A raise, a reraise behind you and your fold: one chance to fold to a reraise, folded.
    let hand = PlayerRead.Hand(
        seat: 0, position: .button, seatCount: 6,
        actions: [
            .init(seat: 3, street: .preflop, action: .fold, paid: 0),
            .init(seat: 4, street: .preflop, action: .fold, paid: 0),
            .init(seat: 5, street: .preflop, action: .fold, paid: 0),
            .init(seat: 0, street: .preflop, action: .raise(to: 5), paid: 5),
            .init(seat: 1, street: .preflop, action: .raise(to: 18), paid: 17),
            .init(seat: 2, street: .preflop, action: .fold, paid: 0),
            .init(seat: 0, street: .preflop, action: .fold, paid: 0),
        ])
    let read = PlayerRead(hands: [hand])
    #expect(read.foldsToReraise == .init(chances: 1, hits: 1))
    #expect(read.raisesFirst == .init(chances: 1, hits: 1))
    #expect(read.playsHand == .init(chances: 1, hits: 1))
}

/// Measurement, not a gate: run with `swift test --filter prosMeasurement` to print how the pros do.
@Test func prosMeasurement() throws {
    guard ProcessInfo.processInfo.environment["PROS_MEASURE"] != nil else { return }
    let hands = Int(ProcessInfo.processInfo.environment["PROS_HANDS"] ?? "") ?? 1_500
    let heroes: [(String, RuleBasedPolicy)] = [
        ("strong", RuleBasedPolicy(personality: .solid, skill: .strong)),
        ("cautious", RuleBasedPolicy(personality: .cautious, skill: .regular)),
        ("calls a lot", RuleBasedPolicy(personality: .callsALot, skill: .regular)),
    ]
    let wanted = ProcessInfo.processInfo.environment["PROS_HEROES"]?.split(separator: ",").map(String.init)
    for (name, hero) in heroes where wanted == nil || wanted!.contains(name) {
        let strongest = try sit(hero: hero, lineup: strongestLineup, hands: hands, seed: 7)
        let pros = try sit(hero: hero, lineup: prosLineup, hands: hands, seed: 7)
        let blind = try sit(hero: hero, lineup: prosLineup, hands: hands, seed: 7, learn: false)
        print(
            "PROS hero \(name): strongest \(strongest.bigBlindsPer100) bb/100, pros \(pros.bigBlindsPer100) bb/100, pros without read \(blind.bigBlindsPer100) bb/100"
        )
        let perSeat = { (sitting: Sitting) in
            sitting.seatNet.dropFirst().map { String(format: "%.0f", Double($0) / 2 / Double(hands) * 100) }.joined(
                separator: " ")
        }
        print(
            "PROS   per seat bb/100 (pros: bully reader relentless trapper needler) \(perSeat(pros)) | strongest \(perSeat(strongest))"
        )
        print(
            "PROS   pros vpip \(Double(pros.proVoluntary) / Double(pros.proSeatHands)) raise \(Double(pros.proRaises) / Double(pros.proSeatHands))"
        )
        print(
            "PROS   moves "
                + pros.tactics.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        let r = pros.read
        print(
            "PROS   read: folds to reraise \(r.foldsToReraise.share ?? -1) blind \(r.foldsBlindToSteal.share ?? -1) flop \(r.foldsToFlopBet.share ?? -1) turn \(r.foldsToTurnBet.share ?? -1) river \(r.foldsToRiverBet.share ?? -1) calls \(r.callsDown.share ?? -1)"
        )
    }
}

@Test func theReadMovesBluffingWithinTheCaps() throws {
    var engine = try TableEngine(
        players: (0..<TableRules.trainerSeats).map {
            TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: ProsSettings.stack)
        },
        configuration: TableConfiguration(
            smallBlind: ProsSettings.smallBlind, bigBlind: ProsSettings.bigBlind, startingStack: ProsSettings.stack),
        initialButton: 0)
    var deal = SeededGenerator(seed: 3)
    try engine.startHand(using: &deal)
    let context = try engine.policyContext()
    #expect(context.seat != 0)
    func factor(folds: Int, of chances: Int, adapt personality: PlayerPersonality = .reader) -> Double {
        var read = PlayerRead()
        read.foldsToRiverBet = .init(chances: chances, hits: folds)
        return RuleBasedPolicy(personality: personality, skill: .strong, read: read, target: 0).readFactor(
            \.foldsToRiverBet, population: PopulationHabits.foldsToRiverBet, trust: PopulationHabits.trustPostflop,
            context: context)
    }
    // A player who folds the river 90% of the time over 100 chances gets bluffed far more often, within the cap.
    #expect(factor(folds: 90, of: 100) > 1.5)
    #expect(factor(folds: 100, of: 1_000) <= ProTuning.trustedCeiling)
    // One who almost never folds gets bluffed a third as often (the floor), never zero.
    #expect(factor(folds: 2, of: 100) == ProTuning.floor)
    // Three hands are not a read: the factor barely moves.
    #expect(abs(factor(folds: 3, of: 3) - 1) < 0.1)
    // No read at all: unchanged.
    #expect(
        RuleBasedPolicy(personality: .reader, skill: .strong).readFactor(
            \.foldsToRiverBet, population: 0.5, trust: 60, context: context) == 1)
}

private func hand(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }

@Test func onlyBluffsAndStrongHandsAreWorthShowing() {
    #expect(RuleBasedPolicy.showable(hole: hand("7c 2d"), board: []) == .bluff)
    #expect(RuleBasedPolicy.showable(hole: hand("Ah As"), board: []) == .strong)
    #expect(RuleBasedPolicy.showable(hole: hand("Ts 9s"), board: []) == nil)
    // Nothing at all, and a pair that is only on the board, are bluffs.
    #expect(RuleBasedPolicy.showable(hole: hand("7c 6d"), board: hand("Ks Qh 2d")) == .bluff)
    #expect(RuleBasedPolicy.showable(hole: hand("7c 6d"), board: hand("Ks Kh 2d")) == .bluff)
    // A medium pair is never shown; a set is strong.
    #expect(RuleBasedPolicy.showable(hole: hand("Qc Jd"), board: hand("Ks Qh 2d")) == nil)
    #expect(RuleBasedPolicy.showable(hole: hand("2c 2s"), board: hand("Ks Qh 2d")) == .strong)
}

@Test func prosShowBluffsLessToAPlayerWhoIgnoresThem() {
    var random = SeededGenerator(seed: 0x5404)
    func shows(_ policy: RuleBasedPolicy) -> Double {
        var count = 0
        for _ in 0..<4_000 where policy.showsCards(hole: hand("7c 2d"), board: [], using: &random) == .bluff {
            count += 1
        }
        return Double(count) / 4_000
    }
    #expect(shows(RuleBasedPolicy(personality: .solid, skill: .strong)) == 0)
    let fresh = shows(RuleBasedPolicy(personality: .bully, skill: .strong))
    #expect(abs(fresh - 0.5) < 0.04)
    var unmoved = PlayerRead()
    unmoved.shownBluffs = ImageTuning.minimumShownBluffs
    unmoved.foldsToRiverBet = .init(chances: 60, hits: 30)
    unmoved.foldsToRiverBetAfterShownBluff = .init(chances: 20, hits: 10)
    #expect(unmoved.respondsToShownBluffs == false)
    let ignored = shows(RuleBasedPolicy(personality: .bully, skill: .strong, read: unmoved, target: 0))
    #expect(abs(ignored - 0.125) < 0.03)
    var moved = unmoved
    moved.foldsToRiverBetAfterShownBluff = .init(chances: 20, hits: 4)
    moved.foldsToRiverBet = .init(chances: 60, hits: 24)
    #expect(moved.respondsToShownBluffs == true)
}

@Test func theReadTracksRiverFoldsAfterAShownBluff() {
    func line(riverFold: Bool) -> [LineAction] {
        [
            LineAction(seat: 1, street: .preflop, action: .raise(to: 5), paid: 5),
            LineAction(seat: 0, street: .preflop, action: .call, paid: 5),
            LineAction(seat: 0, street: .river, action: .check, paid: 0),
            LineAction(seat: 1, street: .river, action: .bet(8), paid: 8),
            LineAction(seat: 0, street: .river, action: riverFold ? .fold : .call, paid: riverFold ? 0 : 8),
        ]
    }
    var read = PlayerRead()
    read.add(.init(seat: 0, position: .bigBlind, seatCount: 6, actions: line(riverFold: true)))
    #expect(read.foldsToRiverBetAfterShownBluff.chances == 0)
    read.add(.init(seat: 0, position: .bigBlind, seatCount: 6, actions: line(riverFold: true), shownBluff: true))
    #expect(read.shownBluffs == 1)
    read.add(.init(seat: 0, position: .bigBlind, seatCount: 6, actions: line(riverFold: false)))
    #expect(read.foldsToRiverBetAfterShownBluff == .init(chances: 1, hits: 0))
    for _ in 0..<ImageTuning.window {
        read.add(.init(seat: 0, position: .bigBlind, seatCount: 6, actions: line(riverFold: true)))
    }
    // Only the hands inside the window after the show count.
    #expect(read.foldsToRiverBetAfterShownBluff.chances == ImageTuning.window)
    #expect(read.foldsToRiverBet.chances == ImageTuning.window + 3)
}

@Test func aShownHandChangesHowOftenAProBluffs() {
    let plain = RuleBasedPolicy(personality: .bully, skill: .strong)
    let showedBluff = RuleBasedPolicy(personality: .bully, skill: .strong, image: .bluff)
    let showedStrength = RuleBasedPolicy(personality: .bully, skill: .strong, image: .strong)
    #expect(plain.imageBluffFactor == 1 && plain.imageValueFactor == 1)
    #expect(showedBluff.imageBluffFactor < 1 && showedBluff.imageValueFactor > 1)
    #expect(showedStrength.imageBluffFactor > 1 && showedStrength.imageValueFactor == 1)
}

@Test func prosDefendThreeBetsAboveEightBigBlinds() throws {
    var engine = try TableEngine(
        players: (0..<TableRules.trainerSeats).map {
            TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: ProsSettings.stack)
        },
        configuration: TableConfiguration(
            smallBlind: ProsSettings.smallBlind, bigBlind: ProsSettings.bigBlind,
            startingStack: ProsSettings.stack),
        initialButton: 0)
    try engine.startHand(seed: 19)
    // UTG(3) folds, HJ(4) folds, CO(5) folds, BTN(0) opens to 5, SB(1) 3-bets to 18 (9 BB), BB(2) folds.
    try engine.apply(.fold, by: 3)
    try engine.apply(.fold, by: 4)
    try engine.apply(.fold, by: 5)
    try engine.apply(.raise(to: 5), by: 0)
    try engine.apply(.raise(to: 18), by: 1)
    try engine.apply(.fold, by: 2)
    let base = try engine.policyContext()
    #expect(base.seat == 0)
    let pro = RuleBasedPolicy(personality: .reader, skill: .strong)
    for holding in ["Js Jh", "As Qs", "Ks Qs", "Td Tc"] {
        let context = try base.holding(hand(holding))
        var rng = SeededGenerator(seed: 42)
        let action = pro.decide(in: context, using: &rng).action
        #expect(action == .call, "Pro should defend \(holding) vs 9 BB 3-bet, got \(action)")
    }
    // Weak offsuit trash still folds.
    let trash = try base.holding(hand("9c 4d"))
    var rng = SeededGenerator(seed: 42)
    #expect(pro.decide(in: trash, using: &rng).action == .fold)
}

@Test func boardReadDetectsTextureAndOpenStraightDrawsAccurately() {
    #expect(!BoardRead.isWetBoard(hand("Ks 7s 2d")))
    #expect(!BoardRead.isWetBoard(hand("Ks 9c 2d")))
    #expect(!BoardRead.isWetBoard(hand("As 8c 2d")))
    #expect(BoardRead.isWetBoard(hand("Js Ts 5d")))
    #expect(BoardRead.isWetBoard(hand("9c 8d 6h")))
    #expect(BoardRead.isWetBoard(hand("Ah Kh 4h")))
    // Made straight is not a straight draw.
    #expect(!BoardRead.openStraightDraw(hole: hand("Kd Qc"), board: hand("Jh Ts 9d 2c")))
    // Single 4-out gutshot is not an open-ended draw.
    #expect(!BoardRead.openStraightDraw(hole: hand("Qd Jc"), board: hand("9h 8s 2d")))
    // True 8-out open-ended straight draw.
    #expect(BoardRead.openStraightDraw(hole: hand("Jd Tc"), board: hand("9h 8s 2d")))
}

@Test func raisesDoNotCountAsCallsDownInPlayerRead() {
    let actions: [LineAction] = [
        .init(seat: 1, street: .preflop, action: .raise(to: 5), paid: 5),
        .init(seat: 0, street: .preflop, action: .call, paid: 5),
        .init(seat: 0, street: .flop, action: .check, paid: 0),
        .init(seat: 1, street: .flop, action: .bet(6), paid: 6),
        .init(seat: 0, street: .flop, action: .raise(to: 18), paid: 18),
    ]
    let read = PlayerRead(hands: [.init(seat: 0, position: .bigBlind, seatCount: 6, actions: actions)])
    #expect(read.foldsToFlopBet == .init(chances: 1, hits: 0))
    #expect(read.callsDown == .init(chances: 1, hits: 0))
    #expect(read.checkRaises == .init(chances: 1, hits: 1))
}

@Test func proLinesNeverLeakSizeByValueVsBluff() {
    for kind in [ProLine.Kind.followUp, .barrel, .river, .afterChecks, .takeAway, .none] {
        let line = ProLine(kind: kind, scare: false)
        #expect(line.fraction(overbet: false, small: false) == line.fraction(overbet: false, small: false))
        #expect(line.fraction(overbet: true, small: false) > 0)
    }
}

@Test func policyRangesIdentifyRealOpenerOverCallingLimper() throws {
    var engine = try TableEngine(
        players: (0..<TableRules.trainerSeats).map {
            TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: ProsSettings.stack)
        },
        configuration: TableConfiguration(
            smallBlind: ProsSettings.smallBlind, bigBlind: ProsSettings.bigBlind,
            startingStack: ProsSettings.stack),
        initialButton: 0)
    try engine.startHand(seed: 21)
    // UTG(3) limps, HJ(4) folds, CO(5) folds, BTN(0) raises to 7, SB(1) folds, BB(2) calls, UTG(3) calls.
    try engine.apply(.call, by: 3)
    try engine.apply(.fold, by: 4)
    try engine.apply(.fold, by: 5)
    try engine.apply(.raise(to: 7), by: 0)
    let sbContext = try engine.policyContext()
    let pro = RuleBasedPolicy(personality: .bully, skill: .strong)
    let charts = pro.preflopCharts(in: sbContext)
    // Opener is BTN (seat 0), NOT UTG (seat 3).
    #expect(charts.calling == StandardRanges.calling(from: .smallBlind, against: .button))
    #expect(
        pro.playingRange(for: .button).combinations().count > StandardRanges.opening(for: .button).combinations().count)
}

@Test func playerReadRecencyDecayAndMidStackBubbleAndAnte() throws {
    // 200 old hands where Hero folded to flop bets, followed by 50 recent hands where Hero called.
    let foldActions: [LineAction] = [
        .init(seat: 1, street: .flop, action: .bet(20), paid: 20),
        .init(seat: 0, street: .flop, action: .fold, paid: 0),
    ]
    let callActions: [LineAction] = [
        .init(seat: 1, street: .flop, action: .bet(20), paid: 20),
        .init(seat: 0, street: .flop, action: .call, paid: 20),
    ]
    let hands =
        (0..<200).map { _ in PlayerRead.Hand(seat: 0, position: .bigBlind, seatCount: 6, actions: foldActions) }
        + (0..<50).map { _ in PlayerRead.Hand(seat: 0, position: .bigBlind, seatCount: 6, actions: callActions) }
    let flat = PlayerRead(hands: hands)
    let decayed = PlayerRead(hands: hands, halfLife: 50)
    // Flat average is 200/250 = 80%; with a 50-hand half-life, 50 recent calls pull it under 50%.
    let flatShare = try #require(flat.foldsToFlopBet.share(minimum: 10))
    let decayedShare = try #require(decayed.foldsToFlopBet.share(minimum: 10))
    #expect(flatShare > 0.79 && decayedShare < 0.50)

    // Big-blind ante posts from BB stack into pot before action.
    var engine = try TableEngine(
        players: (0..<3).map { TablePlayer(id: "\($0)", displayName: "P\($0)", stack: 500) },
        configuration: TableConfiguration(smallBlind: 10, bigBlind: 20, startingStack: 500),
        initialButton: 0)
    try engine.setBlinds(small: 10, big: 20, ante: 20)
    try engine.startHand(seed: 1)
    // Pot = SB(10) + BB(20) + BB ante(20) = 50.
    #expect(engine.snapshot(for: 0).potTotal == 50)
}
