import Foundation
@testable import PokerCore
import Testing

private enum PolicyTestSettings {
    static let mixedHands = 5_000
    static let competitionHands = 20_000
    static let stack = 1_000
    static let smallBlind = 5
    static let bigBlind = 10
    static let stepLimit = 1_000
    static let clearWinningMargin = 5.0  // BB/100: deliberately stronger than merely positive.
    static let percent = 100.0
}

private struct PolicyStatistics {
    var hands = 0, voluntary = 0, raises = 0, facedBet = 0, folds = 0
    var postflopFaced = 0, postflopFolds = 0
    var vpip: Double { Double(voluntary) / Double(max(1, hands)) }
    var pfr: Double { Double(raises) / Double(max(1, hands)) }
    var foldRate: Double { Double(folds) / Double(max(1, facedBet)) }
    var postflopFoldRate: Double { Double(postflopFolds) / Double(max(1, postflopFaced)) }
}

private func policyTable(button: Int) throws -> TableEngine {
    try TableEngine(
        players: (0..<TableRules.trainerSeats).map {
            TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: PolicyTestSettings.stack)
        },
        configuration: TableConfiguration(
            smallBlind: PolicyTestSettings.smallBlind,
            bigBlind: PolicyTestSettings.bigBlind,
            startingStack: PolicyTestSettings.stack), initialButton: button)
}

@Test func policiesAreDeterministicAndContextsHidePrivateCards() throws {
    var engine = try policyTable(button: 0)
    try engine.startHand(seed: 25)
    let context = try engine.policyContext()
    #expect(context.holeCards == engine.snapshot(for: context.seat).seats[context.seat].holeCards)
    #expect(
        engine.snapshot(for: context.seat).seats.enumerated().allSatisfy {
            $0.offset == context.seat || $0.element.holeCards.isEmpty
        })
    // Even an incorrectly combined snapshot is sanitized before a policy can receive it.
    let ordinary = engine.snapshot(for: context.seat)
    let exposedSeats = ordinary.seats.indices.map { engine.snapshot(for: $0).seats[$0] }
    let exposed = TableSnapshot(
        state: ordinary.state, seats: exposedSeats, button: ordinary.button,
        board: ordinary.board, potTotal: ordinary.potTotal, actingSeat: ordinary.actingSeat)
    let sanitized = try PolicyContext(snapshot: exposed, legalActions: context.legalActions, bigBlind: context.bigBlind)
    #expect(sanitized == context)
    for personality in PlayerPersonality.allCases {
        #expect(!personality.description.isEmpty && !personality.counterTip.isEmpty)
        for skill in PlayerSkill.allCases {
            let policy: any PlayerPolicy = RuleBasedPolicy(personality: personality, skill: skill)
            var a = SeededGenerator(seed: 39)
            var b = SeededGenerator(seed: 39)
            #expect(policy.action(in: context, using: &a) == policy.action(in: sanitized, using: &b))
        }
    }
}

@Test func fiveThousandMixedPolicyHandsAreLegalConserveChipsAndMatchPersonalities() throws {
    var dealRNG = SeededGenerator(seed: 0x5000)
    var actionRNG = SeededGenerator(seed: 0xAC710)
    var statistics = Dictionary(uniqueKeysWithValues: PlayerPersonality.allCases.map { ($0, PolicyStatistics()) })
    let roster: [PlayerPersonality] = [.callsALot, .cautious, .aggressive, .wild, .solid, .solid]
    var decisions = 0
    let clock = ContinuousClock()
    let start = clock.now
    for hand in 0..<PolicyTestSettings.mixedHands {
        // Equal 100-BB stacks per hand isolate behavior from bust-outs; button rotates.
        var engine = try policyTable(button: hand % TableRules.trainerSeats)
        let policies = roster.enumerated().map { seat, personality in
            RuleBasedPolicy(
                personality: personality, skill: PlayerSkill.allCases[(hand + seat) % PlayerSkill.allCases.count])
        }
        try engine.startHand(using: &dealRNG)
        var voluntary = Set<Int>()
        var raisers = Set<Int>()
        var steps = 0
        while engine.state != .complete {
            steps += 1
            try #require(steps < PolicyTestSettings.stepLimit, "Policy hand stalled: \(hand)")
            let snapshot = engine.snapshot()
            try #require(
                snapshot.seats.reduce(snapshot.potTotal) { $0 + $1.stack } == PolicyTestSettings.stack
                    * TableRules.trainerSeats)
            try #require(snapshot.seats.reduce(0) { $0 + $1.totalContribution } == snapshot.potTotal)
            if let actor = engine.actingSeat {
                let context = try engine.policyContext()
                let action = policies[actor].action(in: context, using: &actionRNG)
                try #require(context.legalActions.contains(action), "Illegal \(action) from \(policies[actor])")
                let personality = policies[actor].personality
                if context.legalActions.callAmount != nil {
                    statistics[personality]!.facedBet += 1
                    if action == .fold { statistics[personality]!.folds += 1 }
                    if context.state != .preflop {
                        statistics[personality]!.postflopFaced += 1
                        if action == .fold { statistics[personality]!.postflopFolds += 1 }
                    }
                }
                if context.state == .preflop {
                    switch action {
                    case .call: voluntary.insert(actor)
                    case .raise:
                        voluntary.insert(actor)
                        raisers.insert(actor)
                    default: break
                    }
                }
                try engine.apply(action, by: actor)
                decisions += 1
            } else {
                try engine.advance()
            }
        }
        try #require(
            engine.snapshot().seats.reduce(0) { $0 + $1.stack } == PolicyTestSettings.stack * TableRules.trainerSeats)
        for (seat, personality) in roster.enumerated() {
            statistics[personality]!.hands += 1
            if voluntary.contains(seat) { statistics[personality]!.voluntary += 1 }
            if raisers.contains(seat) { statistics[personality]!.raises += 1 }
        }
    }
    let station = statistics[.callsALot]!
    let cautious = statistics[.cautious]!
    let aggressive = statistics[.aggressive]!
    let wild = statistics[.wild]!
    let muchWider = 2.0  // Assert a material ordering, not exact tuned frequencies.
    #expect(station.vpip > cautious.vpip * muchWider)
    #expect(wild.vpip > cautious.vpip * muchWider)
    #expect(aggressive.pfr > station.pfr)
    #expect(wild.pfr > station.pfr)
    for personality in PlayerPersonality.allCases where personality != .cautious {
        #expect(cautious.foldRate > statistics[personality]!.foldRate)
        #expect(cautious.postflopFoldRate > statistics[personality]!.postflopFoldRate)
    }
    for personality in PlayerPersonality.allCases {
        let s = statistics[personality]!
        print(
            "PERSONALITY \(personality.rawValue): VPIP=\(s.vpip), raise=\(s.pfr), fold to bet=\(s.foldRate), postflop fold=\(s.postflopFoldRate)"
        )
    }
    print(
        "POLICY MIXED: \(PolicyTestSettings.mixedHands) hands, \(decisions) legal decisions in \(start.duration(to: clock.now))"
    )
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["POKERCORE_POLICY_LONG"] == "1"))
func strongSolidBeatsBeginnerCallersOverTwentyThousandHands() throws {
    var dealRNG = SeededGenerator(seed: 0x20000)
    var actionRNG = SeededGenerator(seed: 0x50_11D)
    let solid = RuleBasedPolicy(personality: .solid, skill: .strong)
    let caller = RuleBasedPolicy(personality: .callsALot, skill: .beginner)
    var winnings = 0
    var squaredWinnings = 0.0
    var decisions = 0
    let clock = ContinuousClock()
    let start = clock.now
    for hand in 0..<PolicyTestSettings.competitionHands {
        var engine = try policyTable(button: hand % TableRules.trainerSeats)
        try engine.startHand(using: &dealRNG)
        var steps = 0
        while engine.state != .complete {
            steps += 1
            try #require(steps < PolicyTestSettings.stepLimit)
            if let actor = engine.actingSeat {
                let context = try engine.policyContext()
                let policy = actor == engine.humanSeat ? solid : caller
                let action = policy.action(in: context, using: &actionRNG)
                try #require(context.legalActions.contains(action))
                try engine.apply(action, by: actor)
                decisions += 1
            } else {
                try engine.advance()
            }
        }
        let final = engine.snapshot()
        try #require(final.seats.reduce(0) { $0 + $1.stack } == PolicyTestSettings.stack * TableRules.trainerSeats)
        let won = final.seats[engine.humanSeat].stack - PolicyTestSettings.stack
        winnings += won
        squaredWinnings += pow(Double(won) / Double(PolicyTestSettings.bigBlind), 2)
    }
    let count = Double(PolicyTestSettings.competitionHands)
    let mean = Double(winnings) / Double(PolicyTestSettings.bigBlind) / count
    let bb100 = mean * PolicyTestSettings.percent
    let standardError100 = sqrt(max(0, squaredWinnings / count - mean * mean) / count) * PolicyTestSettings.percent
    #expect(bb100 > PolicyTestSettings.clearWinningMargin)
    // A clear margin must also exceed sampling noise, not just a positive point estimate.
    let confidenceMultiplier = 1.96
    #expect(bb100 - confidenceMultiplier * standardError100 > 0)
    print(
        "SOLID COMPETITION: \(PolicyTestSettings.competitionHands) hands; \(bb100) BB/100; 95% interval ±\(confidenceMultiplier * standardError100); \(decisions) decisions; \(start.duration(to: clock.now))"
    )
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["POKERCORE_POLICY_BENCHMARK"] == "1"))
func policyDecisionLatency() throws {
    let repetitions = 200
    let maximumSeconds = 0.100
    var engine = try policyTable(button: 0)
    try engine.startHand(seed: 81)
    // Force all six players to see a flop, so sampling faces the largest supported trainer field.
    while engine.state == .preflop {
        if let actor = engine.actingSeat, let legal = engine.legalActions {
            try engine.apply(legal.canCheck ? .check : .call, by: actor)
        } else {
            try engine.advance()
        }
    }
    let context = try engine.policyContext()
    let policy = RuleBasedPolicy(personality: .solid, skill: .strong)
    var rng = SeededGenerator(seed: 51)
    var times: [Double] = []
    let attosecondsPerSecond = 1e18
    let millisecondsPerSecond = 1_000.0
    for _ in 0..<repetitions {
        let clock = ContinuousClock()
        let start = clock.now
        let action = policy.action(in: context, using: &rng)
        let elapsed = start.duration(to: clock.now).components
        times.append(Double(elapsed.seconds) + Double(elapsed.attoseconds) / attosecondsPerSecond)
        #expect(context.legalActions.contains(action))
    }
    times.sort()
    #expect(times.last! < maximumSeconds)
    print(
        "POLICY LATENCY six-way flop: median=\(times[times.count / 2] * millisecondsPerSecond)ms, max=\(times.last! * millisecondsPerSecond)ms"
    )
}

@Test func shortStackCallPriceExcludesUnwinnableEarlierStreetContributions() throws {
    let shortStack = 50
    let deepStack = 200
    let flopBet = 90
    var engine = try TableEngine(
        players: [shortStack, deepStack, deepStack].enumerated().map {
            TablePlayer(id: "\($0.offset)", displayName: "Seat \($0.offset)", stack: $0.element)
        },
        configuration: TableConfiguration(
            smallBlind: PolicyTestSettings.smallBlind,
            bigBlind: PolicyTestSettings.bigBlind,
            startingStack: deepStack))
    try engine.startHand(seed: 81)
    while engine.state == .preflop {
        if let actor = engine.actingSeat, let legal = engine.legalActions {
            try engine.apply(legal.canCheck ? .check : .call, by: actor)
        } else {
            try engine.advance()
        }
    }
    try engine.apply(.bet(flopBet), by: 1)
    try engine.apply(.call, by: 2)
    let context = try engine.policyContext()
    #expect(context.seat == 0)
    #expect(context.legalActions.callAmount == 40)
    #expect(context.pot == 210)
    #expect(context.potAvailableToCall == 110)
    #expect(try PotOdds.price(call: 40, pot: context.potAvailableToCall) == 40.0 / 150.0)
}

@Test(arguments: [PlayerPersonality.callsALot, .cautious])
func quietPreflopRaiseSharesMeasurement(personality: PlayerPersonality) throws {
    let repetitions = 200
    let minimumAcesFrequency = 0.60
    var engine = try policyTable(button: 0)
    try engine.startHand(seed: 11)
    let original = try engine.policyContext()
    let rankedPolicy = RuleBasedPolicy(personality: personality, skill: .regular)
    let ranked = HandClass.allCases.map { hand in
        let cards = try! HandRange(hand.description).combinations().first!.cards
        return (hand, cards, rankedPolicy.startingPercentile(cards: cards))
    }.sorted { $0.2 < $1.2 }
    print(
        "STARTING \(personality): "
            + ranked.filter { $0.2 < personality.parameters.preflopRaiseShare }
            .map { $0.0.description }.joined(separator: ", "))
    if personality == .callsALot {
        print("RANKED STARTING HANDS: " + ranked.map { "\($0.0):\($0.2)" }.joined(separator: ", "))
    }
    for skill in PlayerSkill.allCases {
        let policy = RuleBasedPolicy(personality: personality, skill: skill)
        var outsideRaises = 0
        var acesRaises = 0
        for (hand, cards, percentile) in ranked {
            let context = try original.holding(cards)
            for seed in 0..<repetitions {
                var random = SeededGenerator(seed: UInt64(seed))
                if case .raise = policy.action(in: context, using: &random) {
                    if percentile >= personality.parameters.preflopRaiseShare { outsideRaises += 1 }
                    if hand == HandClass("AA")! { acesRaises += 1 }
                }
            }
        }
        let acesFrequency = Double(acesRaises) / Double(repetitions)
        print(
            "PREFLOP \(personality) \(skill): outside raises \(outsideRaises), aces \(acesRaises)/\(repetitions) = \(acesFrequency)"
        )
        #expect(outsideRaises == 0)
        #expect(acesFrequency >= minimumAcesFrequency)
    }
}
