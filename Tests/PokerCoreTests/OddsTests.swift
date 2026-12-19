import Foundation
@testable import PokerCore
import Testing

private func oddsCards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
private let equityTolerance = 0.015
private let referenceSamples = 30_000

@Test func startingClassesAndWeightedRangeRoundTrips() throws {
    let classCount = 169
    let pairCount = 6
    let suitedCount = 4
    let offsuitCount = 12
    #expect(HandClass.allCases.count == classCount)
    #expect(Set(HandClass.allCases).count == classCount)
    #expect(HandClass("77")?.combinationCount == pairCount)
    #expect(HandClass("AKs")?.combinationCount == suitedCount)
    #expect(HandClass("T9o")?.combinationCount == offsuitCount)
    #expect(HandClass.allCases.reduce(0) { $0 + $1.combinationCount } == HandRange.totalCombinations)
    #expect(HandRange.all.percentage == 100)
    for hand in HandClass.allCases {
        #expect(HandClass(hand.description) == hand)
        #expect(hand.combinations.count == hand.combinationCount)
        for cards in hand.combinations { #expect(try HandClass(cards: cards) == hand) }
    }
    for notation in ["22+, A2s+, K9s+, ATo+, KQo, 76s", "AA:0.25, AKs:0.5, 22:0", "A5s-A2s, 77-TT, AK", ""] {
        let parsed = try HandRange(notation)
        #expect(try HandRange(parsed.description) == parsed)
    }
    let range = try HandRange("AA, AKs:0.5, AKo:0.25")
    let weightedCombos = 6.0 + 4.0 * 0.5 + 12.0 * 0.25
    #expect(abs(range.percentage - weightedCombos / 1_326.0 * 100) < 0.000001)
    let blocked = range.combinations(excluding: oddsCards("As Kd"))
    #expect(blocked.allSatisfy { Set($0.cards).isDisjoint(with: oddsCards("As Kd")) })
    #expect(blocked.filter { $0.weight == 1 }.count == 3)
    #expect(blocked.filter { $0.weight == 0.5 }.count == 2)
    #expect(try HandRange("22+").combinations().count == 13 * pairCount)
    #expect(try HandRange("A2s+").combinations().count == 12 * suitedCount)
    #expect(try HandRange("ATo+").combinations().count == 4 * offsuitCount)
    #expect(HandRange.all.combinations(excluding: oddsCards("As Kd")).count == 50 * 49 / 2)
    for invalid in ["AKx", "77s", "KAo", "AA,", "AA:-0.1", "AA:nan", "AA:1.1", "A2s-KQs", "+", "AA::1"] {
        #expect(throws: (any Error).self) { try HandRange(invalid) }
    }
}

@Test func referenceEquitiesAndExactTurnAgreement() throws {
    var rng = SeededGenerator(seed: 0xE917)
    let aa = try EquityCalculator.calculate(
        hero: oddsCards("As Ah"), board: [], opponents: [.exact(oddsCards("Kc Kd"))],
        sampleCount: referenceSamples, using: &rng)
    let ak = try EquityCalculator.calculate(
        hero: oddsCards("As Ks"), board: [], opponents: [.exact(oddsCards("Qc Qd"))],
        sampleCount: referenceSamples, using: &rng)
    let draw = try EquityCalculator.calculate(
        hero: oddsCards("Ah Kh"), board: oddsCards("Qh 7h 2c"),
        opponents: [.exact(oddsCards("Qs Jd"))], using: &rng)
    #expect(abs(aa.equity - 0.82) < equityTolerance)
    #expect(abs(ak.equity - 0.46) < equityTolerance)
    #expect((0.50...0.55).contains(draw.equity))
    #expect(aa.sampleCount == referenceSamples && !aa.isExact)
    #expect(draw.isExact && draw.sampleCount == 45 * 44 / 2)
    let hero = oddsCards("Ah Kh")
    let board = oddsCards("Qh 7h 2c 3d")
    let villains: [EquityOpponent] = [.exact(oddsCards("Qs Jd"))]
    let exact = try EquityCalculator.calculate(hero: hero, board: board, opponents: villains, using: &rng)
    let sampled = try EquityCalculator.calculate(
        hero: hero, board: board, opponents: villains,
        sampleCount: referenceSamples, exactThreshold: 0, using: &rng)
    #expect(exact.isExact && exact.sampleCount == 44)
    #expect(abs(exact.equity - sampled.equity) < equityTolerance)
    let nuts = try EquityCalculator.calculate(
        hero: oddsCards("Ah Kh"), board: oddsCards("Qh Jh Th 2c 3d"),
        opponents: [.range(.all)], using: &rng)
    #expect(nuts.equity == 1 && nuts.win == 1 && nuts.tie == 0 && nuts.isExact)
    print(
        "EQUITY: AA/KK=\(aa.equity), AKs/QQ=\(ak.equity), draw/top pair=\(draw.equity), turn exact=\(exact.equity), sampled=\(sampled.equity)"
    )
}

@Test func weightedEquityMultiwayTiesBlockersAndReproducibility() throws {
    let board = oddsCards("2c 3d 7h 9s Jc")
    let hero = oddsCards("Qh Qd")
    let range = try HandRange("AA:0.25, TT")
    var rng = SeededGenerator(seed: 123)
    let result = try EquityCalculator.calculate(hero: hero, board: board, opponents: [.range(range)], using: &rng)
    #expect(result.isExact && result.sampleCount == 12)
    #expect(abs(result.equity - 0.8) < 0.000001)
    let multiway = try EquityCalculator.calculate(
        hero: oddsCards("2c 3c"), board: oddsCards("As Ks Qs Js Ts"),
        opponents: [.exact(oddsCards("4h 5h")), .range(try HandRange("66"))], using: &rng)
    #expect(multiway.win == 0 && multiway.tie == 1)
    #expect(abs(multiway.equity - 1.0 / 3.0) < 0.000001)
    // Overlapping weighted ranges exercise conditioning on joint compatibility and seat symmetry.
    let overlapping: [EquityOpponent] = [
        .range(try HandRange("AA:0.1, KK, AKs:0.5")), .range(try HandRange("AA, KK:0.2")),
    ]
    let exact = try EquityCalculator.calculate(hero: hero, board: board, opponents: overlapping, using: &rng)
    let mc = try EquityCalculator.calculate(
        hero: hero, board: board, opponents: overlapping,
        sampleCount: referenceSamples, exactThreshold: 0, using: &rng)
    let reversed = try EquityCalculator.calculate(
        hero: hero, board: board, opponents: overlapping.reversed(), using: &rng)
    #expect(abs(exact.equity - mc.equity) < equityTolerance)
    #expect(abs(exact.equity - reversed.equity) < 0.000001)
    var first = SeededGenerator(seed: 7)
    var second = SeededGenerator(seed: 7)
    let a = try EquityCalculator.calculate(
        hero: hero, board: [], opponents: [.range(.all)], sampleCount: 100, using: &first)
    let b = try EquityCalculator.calculate(
        hero: hero, board: [], opponents: [.range(.all)], sampleCount: 100, using: &second)
    #expect(a == b)
    #expect(throws: EquityError.invalidCards) {
        try EquityCalculator.calculate(hero: hero, board: board, opponents: [.exact(hero)], using: &rng)
    }
    #expect(throws: EquityError.invalidBoard) {
        try EquityCalculator.calculate(hero: hero, board: oddsCards("2s"), opponents: [.range(.all)], using: &rng)
    }
    #expect(throws: EquityError.noCompatibleHoldings) {
        try EquityCalculator.calculate(
            hero: oddsCards("As Ah"), board: oddsCards("Ac Ad 2c 3d 4h"),
            opponents: [.range(try HandRange("AA"))], using: &rng)
    }
    #expect(throws: EquityError.noCompatibleHoldings) {
        try EquityCalculator.calculate(
            hero: oddsCards("As Ah"), board: board,
            opponents: [.range(try HandRange("AA")), .range(try HandRange("AA"))], using: &rng)
    }
}

@Test func potPricesVerdictsAndDrawExplanations() throws {
    let price = 8.0 / 27.0
    #expect(try PotOdds.price(call: 8, pot: 19) == price)
    #expect(try PotOdds.compare(equity: price, call: 8, pot: 19).verdict == .close)
    #expect(try PotOdds.compare(equity: price + 0.05, call: 8, pot: 19).verdict == .profitable)
    let below = try PotOdds.compare(equity: price - 0.05, call: 8, pot: 19)
    #expect(below.verdict == .unprofitable && abs(below.margin + 0.05) < 0.000001)
    #expect(try PotOdds.price(call: 0, pot: 0) == 0)
    #expect(try PotOdds.price(call: Int.max, pot: Int.max) == 0.5)
    #expect(throws: PotOddsError.invalidAmount) { try PotOdds.price(call: -1, pot: 19) }
    #expect(throws: PotOddsError.invalidEquity) { try PotOdds.compare(equity: .nan, call: 8, pot: 19) }
    let combo = try DrawOuts.count(hero: oddsCards("Ah Kh"), board: oddsCards("Qh 7h 2c"))
    #expect(combo.flush.count == 9 && combo.overcards.count == 6 && combo.uniqueOuts.count == 15)
    let overlapping = try DrawOuts.count(hero: oddsCards("Ah Kd"), board: oddsCards("Qh 7h 2h"))
    #expect(overlapping.flush.count == 9 && overlapping.overcards.count == 6 && overlapping.uniqueOuts.count == 14)
    let open = try DrawOuts.count(hero: oddsCards("8h 9h"), board: oddsCards("6c 7d Ks"))
    #expect(open.openEndedStraight.count == 8 && open.gutshotStraight.isEmpty)
    let gut = try DrawOuts.count(hero: oddsCards("8h 9h"), board: oddsCards("5c 7d Ks"))
    #expect(gut.gutshotStraight.count == 4 && gut.openEndedStraight.isEmpty)
    let wheel = try DrawOuts.count(hero: oddsCards("Ah 2h"), board: oddsCards("3c 4d Ks"))
    #expect(wheel.gutshotStraight.count == 4 && wheel.openEndedStraight.isEmpty)
    let dead = try DrawOuts.count(hero: oddsCards("8h 9h"), board: oddsCards("6c 7d Ks"), deadCards: oddsCards("Th 5h"))
    #expect(dead.openEndedStraight.count == 6)
    #expect(try DrawOuts.count(hero: oddsCards("Ah Kh"), board: oddsCards("Qh 7h 2c 3d 4s")).uniqueOuts.isEmpty)
    #expect(try DrawOuts.count(hero: oddsCards("2c 3d"), board: oddsCards("6h 7h 8h 9h")).uniqueOuts.isEmpty)
    #expect(try DrawOuts.count(hero: oddsCards("Ac Ad"), board: oddsCards("6h 7h 9s")).overcards.isEmpty)
    // Made flush does not also report Ace overcard outs.
    #expect(try DrawOuts.count(hero: oddsCards("Ah Th"), board: oddsCards("9h 8h 7h")).overcards.isEmpty)
}

@Test func standardRangesAreSaneAndWidenWithPosition() {
    let positions: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind]
    let percentages = positions.map { StandardRanges.opening(for: $0).percentage }
    for percentage in percentages { #expect((12...55).contains(percentage)) }
    for index in 1..<4 { #expect(percentages[index] > percentages[index - 1]) }
    #expect(StandardRanges.opening(for: .bigBlind).percentage == 0)
    #expect(
        StandardRanges.calling(from: .bigBlind, against: .button).percentage
            > StandardRanges.calling(from: .bigBlind, against: .underTheGun).percentage)
    print("STANDARD OPENINGS: \(zip(positions, percentages).map { "\($0.rawValue)=\($1)%" }.joined(separator: ", "))")
}

@Test func flopRangeEquityTiming() throws {
    var rng = SeededGenerator(seed: 0xF10F)
    let clock = ContinuousClock()
    let start = clock.now
    let result = try EquityCalculator.calculate(
        hero: oddsCards("Ah Kh"), board: oddsCards("Qh 7h 2c"),
        opponents: [.range(StandardRanges.opening(for: .button))], using: &rng)
    print("FLOP RANGE: \(result.sampleCount) deals, equity=\(result.equity), elapsed=\(start.duration(to: clock.now))")
    #expect(result.sampleCount == EquityCalculator.defaultSampleCount && !result.isExact)
}
