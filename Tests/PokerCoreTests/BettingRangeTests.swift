import Foundation
@testable import PokerCore
import Testing

private enum BettingTest {
    static let seed: UInt64 = 91
    static let pot = 90
    static let bet = 60
    static let stack = 1_000
    #if DEBUG
        static let timingCeiling = 15.0
    #else
        static let timingCeiling = 0.5
    #endif
    static func cards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
    static let hero = cards("Ts Td")
    static let dryBoard = cards("Kc 9h 7d 4s 2c")
    static func context(raise: Bool = false, board: [Card] = dryBoard) throws -> PolicyContext {
        let seats = (0...1).map { seat in
            SeatSnapshot(
                playerID: "\(seat)", displayName: seat == 0 ? "Otis" : "You", stack: stack,
                position: seat == 0 ? .bigBlind : .button, folded: false, isAllIn: false,
                streetBet: raise && seat == 1 ? bet : 0, totalContribution: pot / 2 + (raise && seat == 1 ? bet : 0),
                holeCards: seat == 0 ? cards("As Ad") : [])
        }
        return try PolicyContext(
            snapshot: .init(
                state: board.count == PokerRules.flopBoardCards
                    ? .flop : board.count == PokerRules.turnBoardCards ? .turn : .river, seats: seats, button: 1,
                board: board,
                potTotal: pot + (raise ? bet : 0), actingSeat: 0),
            legalActions: .init(
                canFold: true, canCheck: !raise, callAmount: raise ? bet : nil,
                betRange: raise ? nil : 2...stack, raiseRange: raise ? (bet * 2)...stack : nil), bigBlind: 2)
    }
    static func strongShare(_ result: BettingRangeResult, board: [Card], minimum: HandCategory) throws -> Double {
        let total = result.combinations.reduce(0) { $0 + $1.weight }
        let strong = try result.combinations.filter {
            let value = try HandEvaluator.evaluate($0.cards + board)
            return value.category > minimum
                || (value.category == minimum
                    && (minimum != .onePair || value.tieBreakRanks[0] >= board.map(\.rank).max()!))
        }.reduce(0) { $0 + $1.weight }
        return strong / total
    }
}

@Test func bettingRangeAuthoredRiverCases() throws {
    let context = try BettingTest.context()
    for (personality, skill) in [(PlayerPersonality.cautious, PlayerSkill.regular), (.wild, .beginner)] {
        let policy = RuleBasedPolicy(personality: personality, skill: skill)
        let result = try policy.bettingRange(
            for: .bigBlind, context: context, action: .bet(BettingTest.bet),
            excluding: BettingTest.hero, seed: BettingTest.seed)
        let strong = try BettingTest.strongShare(result, board: context.board, minimum: .onePair)
        var random = SeededGenerator(seed: BettingTest.seed)
        let full = try EquityCalculator.calculate(
            hero: BettingTest.hero, board: context.board,
            opponents: [.range(policy.playingRange(for: .bigBlind))], using: &random
        ).equity
        let filtered = try EquityCalculator.calculate(
            hero: BettingTest.hero, board: context.board,
            opponents: [result.opponent], using: &random
        ).equity
        print(
            "BETTING \(personality): top pair+ \(strong), full \(full), filtered \(filtered), fallback \(result.usedFallback)"
        )
        if personality == .cautious {
            #expect(strong >= 0.85)
            #expect(full - filtered >= 0.15)
        } else {
            #expect(1 - strong >= 0.25)
        }
        #expect(
            result
                == (try policy.bettingRange(
                    for: .bigBlind, context: context, action: .bet(BettingTest.bet),
                    excluding: BettingTest.hero, seed: BettingTest.seed)))
        for combo in result.combinations {
            #expect(
                Set(combo.cards + context.board + BettingTest.hero).count == combo.cards.count + context.board.count
                    + BettingTest.hero.count)
            #expect((0...1).contains(combo.weight))
        }
    }
}

@Test func callerRaisePolicyMeasurement() throws {
    let context = try BettingTest.context(raise: true)
    let result = try RuleBasedPolicy(personality: .callsALot, skill: .beginner).bettingRange(
        for: .bigBlind,
        context: context, action: .raise(to: 180), excluding: BettingTest.hero, seed: BettingTest.seed)
    let strong = try BettingTest.strongShare(result, board: context.board, minimum: .twoPair)
    let topPair = try BettingTest.strongShare(result, board: context.board, minimum: .onePair)
    print("BETTING calls-a-lot raise: two pair+ \(strong), top pair+ \(topPair), fallback \(result.usedFallback)")
    // A quiet raise must support the coach's strong-hand lesson, measured through live inference.
    #expect(topPair >= 0.90)
    #expect(strong >= 0.60)
    #expect(!result.usedFallback)
}

@Test func bettingFallbackAndUnbetPrior() throws {
    let policy = RuleBasedPolicy(personality: .cautious, skill: .regular)
    let context = try BettingTest.context()
    let result = try policy.bettingRange(
        for: .bigBlind, context: context, action: .bet(BettingTest.stack),
        excluding: BettingTest.hero, seed: BettingTest.seed)
    #expect(result.usedFallback)
    #expect(result.assumption(name: "Otis") == "Against the stronger hands Otis usually plays.")
    let unbet = try policy.bettingRange(
        for: .bigBlind, context: context, action: .check,
        excluding: BettingTest.hero, seed: BettingTest.seed)
    #expect(!unbet.usedFallback && !unbet.conditionedOnAction)
    #expect(
        unbet.combinations
            == policy.playingRange(for: .bigBlind).combinations(excluding: context.board + BettingTest.hero))
}

@Test(
    .serialized, arguments: [PokerRules.flopBoardCards, PokerRules.turnBoardCards, PokerRules.riverBoardCards],
    PlayerSkill.allCases)
func bettingRangeTiming(boardCount: Int, skill: PlayerSkill) throws {
    let context = try BettingTest.context(board: Array(BettingTest.dryBoard.prefix(boardCount)))
    let start = ContinuousClock.now
    let result = try RuleBasedPolicy(personality: .wild, skill: skill).bettingRange(
        for: .bigBlind,
        context: context, action: .bet(BettingTest.bet), excluding: BettingTest.hero, seed: BettingTest.seed)
    let duration = start.duration(to: .now)
    print(
        "BETTING timing \(skill), \(boardCount) board cards: \(duration), \(result.combinations.count) retained hands")
    #expect(duration < .seconds(BettingTest.timingCeiling))
}

@Test func preparedPolicySamplingMatchesIndependentShowdownCalculation() throws {
    let samples = 20_000
    let tolerance = 0.02
    let hero = BettingTest.cards("As Qs")
    for board in [BettingTest.cards("Ks 8s 3c"), BettingTest.dryBoard] {
        for count in [1, 3] {
            let opponents = Array(repeating: EquityOpponent.range(StandardRanges.limped), count: count)
            let sampler = PolicyEquitySampler(board: board, opponents: opponents)
            var preparedRandom = SeededGenerator(seed: BettingTest.seed)
            var referenceRandom = SeededGenerator(seed: BettingTest.seed)
            let prepared = try sampler.calculate(hero: hero, samples: samples, using: &preparedRandom)
            let reference = try EquityCalculator.calculate(
                hero: hero, board: board, opponents: opponents,
                sampleCount: samples, exactThreshold: 0, using: &referenceRandom
            ).equity
            #expect(abs(prepared - reference) < tolerance)
        }
    }
}

@Test func everyPersonalityProducesBlockedUniqueWeightsAndHonestFallback() throws {
    let context = try BettingTest.context()
    for personality in PlayerPersonality.allCases {
        let policy = RuleBasedPolicy(personality: personality, skill: .regular)
        for action in [PlayerAction.bet(BettingTest.bet), .bet(BettingTest.stack), .check] {
            let result = try policy.bettingRange(
                for: .bigBlind, context: context, action: action,
                excluding: BettingTest.hero, seed: BettingTest.seed)
            #expect(!result.combinations.isEmpty)
            #expect(Set(result.combinations.map(\.mask)).count == result.combinations.count)
            for hand in result.combinations {
                #expect(hand.mask & (context.board + BettingTest.hero).reduce(0, { $0 | $1.identityBit }) == 0)
                #expect((0...1).contains(hand.weight))
            }
            let text = result.assumption(name: "Otis")
            #expect(
                text.range(
                    of: #"\b(equity|pot odds|outs|solver|optimal|GTO|range)\b"#,
                    options: [.regularExpression, .caseInsensitive]) == nil)
            if result.usedFallback {
                let prior = policy.playingRange(for: .bigBlind).combinations(
                    excluding: context.board + BettingTest.hero)
                let expected = Int((Double(prior.count) * BettingRangeRules.fallbackShare).rounded(.up))
                #expect(result.combinations.count == expected)
                let retained = Set(result.combinations.map(\.mask))
                let weakest = try result.combinations.map { try HandEvaluator.evaluate($0.cards + context.board) }
                    .min()!
                let discarded = try prior.filter { !retained.contains($0.mask) }.map {
                    try HandEvaluator.evaluate($0.cards + context.board)
                }
                #expect(discarded.allSatisfy { $0 <= weakest })
            }
        }
    }
}

@Test func observationDiscardsPrivateCardsAndPreflopCallsDifferFromRaises() throws {
    let context = try BettingTest.context()
    let otherCards = try context.holding(BettingTest.cards("Qs Qd"))
    let a = try PolicyObservation(context: context, action: .bet(BettingTest.bet))
    let b = try PolicyObservation(context: otherCards, action: .bet(BettingTest.bet))
    #expect(a.context == b.context)
    let policy = RuleBasedPolicy(personality: .solid, skill: .strong)
    var engine = try TableEngine(
        players: [
            TablePlayer(id: "0", displayName: "You", stack: BettingTest.stack),
            TablePlayer(id: "1", displayName: "Suki", stack: BettingTest.stack),
        ],
        configuration: .init(smallBlind: 1, bigBlind: 2, startingStack: BettingTest.stack), initialButton: 0)
    try engine.startHand(seed: BettingTest.seed)
    try engine.apply(.raise(to: 6), by: engine.actingSeat!)
    let before = try engine.policyContext()
    let call = try policy.bettingRange(
        for: .bigBlind, context: context, action: .bet(BettingTest.bet),
        excluding: BettingTest.hero, preflop: .init(context: before, action: .call), seed: BettingTest.seed)
    let raise = try policy.bettingRange(
        for: .bigBlind, context: context, action: .bet(BettingTest.bet),
        excluding: BettingTest.hero, preflop: .init(context: before, action: .raise(to: 18)), seed: BettingTest.seed)
    #expect(call.combinations != raise.combinations)
    #expect(!call.combinations.contains { $0.cards.allSatisfy { $0.rank == .ace } })
    #expect(raise.combinations.contains { $0.cards.allSatisfy { $0.rank == .ace } })
}

@Test func concreteWeightsReachTheMultiOpponentShowdownCalculation() throws {
    let winningWeight = 0.75
    let hands = [
        WeightedCombination(cards: BettingTest.cards("Ah Ad"), weight: 1 - winningWeight),
        WeightedCombination(cards: BettingTest.cards("8s 8d"), weight: winningWeight),
    ]
    var random = SeededGenerator(seed: BettingTest.seed)
    let result = try EquityCalculator.calculate(
        hero: BettingTest.hero, board: BettingTest.dryBoard,
        opponents: [.weighted(hands), .exact(BettingTest.cards("As Qh"))], using: &random)
    #expect(result.isExact)
    #expect(result.equity == winningWeight)
    #expect(result.sampleCount == hands.count)
}

@Test func cautiousRaisePolicyMeasurement() throws {
    let context = try BettingTest.context(raise: true)
    let raiseTotal = 180  // Same observed raise as the caller fixture: 60 to call plus 120 more.
    let result = try RuleBasedPolicy(personality: .cautious, skill: .regular).bettingRange(
        for: .bigBlind,
        context: context, action: .raise(to: raiseTotal), excluding: BettingTest.hero, seed: BettingTest.seed)
    let topPair = try BettingTest.strongShare(result, board: context.board, minimum: .onePair)
    let twoPair = try BettingTest.strongShare(result, board: context.board, minimum: .twoPair)
    print("BETTING cautious raise: top pair+ \(topPair), two pair+ \(twoPair), fallback \(result.usedFallback)")
    #expect(!result.usedFallback)
    #expect(topPair >= 0.95)
    // Measured 2026-11-14: about 28% two pair or better. This player enters with few hands, mostly
    // pairs and big aces, so its strong hands on this board are mostly top pair with an ace.
    #expect(twoPair >= 0.20)
}

@Test func wildRaiseKeepsWeakHandsMeasurement() throws {
    let context = try BettingTest.context(raise: true)
    let raiseTotal = 180  // Identical size to both quiet-player measurements.
    let result = try RuleBasedPolicy(personality: .wild, skill: .beginner).bettingRange(
        for: .bigBlind,
        context: context, action: .raise(to: raiseTotal), excluding: BettingTest.hero, seed: BettingTest.seed)
    let weak = 1 - (try BettingTest.strongShare(result, board: context.board, minimum: .onePair))
    print("BETTING wild raise: worse than top pair \(weak), fallback \(result.usedFallback)")
    #expect(!result.usedFallback)
    #expect(weak >= 0.25)
}
