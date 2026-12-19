@testable import PokerCore
import Testing

@Test(arguments: [
    ("As Kd 9h 7c 3s", HandCategory.highCard, [Rank.ace, .king, .nine, .seven, .three]),
    ("As Ad Kh 7c 3s", .onePair, [.ace, .king, .seven, .three]),
    ("Ks Kd 8h 8c Js", .twoPair, [.king, .eight, .jack]),
    ("As Ad Ah 7c 3s", .threeOfAKind, [.ace, .seven, .three]),
    ("9s 8d 7h 6c 5s", .straight, [.nine]),
    ("As Js 9s 7s 3s", .flush, [.ace, .jack, .nine, .seven, .three]),
    ("As Ad Ah 7c 7s", .fullHouse, [.ace, .seven]),
    ("As Ad Ah Ac 3s", .fourOfAKind, [.ace, .three]),
    ("As Ks Qs Js Ts", .straightFlush, [.ace]),
])
func everyCategory(fixture: (String, HandCategory, [Rank])) throws {
    let value = try HandEvaluator.evaluate(cards(fixture.0))
    #expect(value.category == fixture.1)
    #expect(value.tieBreakRanks == fixture.2)
    #expect(!value.describe().isEmpty)
}

@Test func categoryOrderingAndDescriptions() throws {
    let fixtures = [
        "As Kd 9h 7c 3s", "2s 2d Kh 7c 3s", "2s 2d 3h 3c Ks",
        "2s 2d 2h 7c 3s", "6s 5d 4h 3c 2s", "Ks Js 9s 7s 3s",
        "2s 2d 2h 7c 7s", "2s 2d 2h 2c 3s", "6s 5s 4s 3s 2s",
    ]
    let values = try fixtures.map { try HandEvaluator.evaluate(cards($0)) }
    for (weaker, stronger) in zip(values, values.dropFirst()) { #expect(weaker < stronger) }
    let twoPair = try HandEvaluator.evaluate(cards("Ks Kd 8h 8c Js"))
    #expect(twoPair.describe() == "Two pair, kings and eights, jack kicker")
    let fullHouse = try HandEvaluator.evaluate(cards("6s 6d 6h Ac As"))
    #expect(fullHouse.description == "Full house, sixes full of aces")
}

@Test func specialSevenCardHoldings() throws {
    let wheel = try HandEvaluator.evaluate(cards("As 2d 3h 4c 5s"))
    let sixHigh = try HandEvaluator.evaluate(cards("2s 3d 4h 5c 6s"))
    #expect(wheel.category == .straight)
    #expect(wheel.tieBreakRanks == [.five])
    #expect(wheel < sixHigh)
    let broadway = try HandEvaluator.evaluate(cards("As Kd Qh Jc Ts 2d 3c"))
    #expect(broadway.category == .straight)
    #expect(broadway.tieBreakRanks == [.ace])
    let falseStraightFlush = try HandEvaluator.evaluate(cards("Ah Kh Qh 8h 2h Js Tc"))
    #expect(falseStraightFlush.category == .flush)
    let straightFlush = try HandEvaluator.evaluate(cards("9h 8h 7h 6h 5h As Kc"))
    #expect(straightFlush.category == .straightFlush)
    #expect(falseStraightFlush < straightFlush)
    let twoTrips = try HandEvaluator.evaluate(cards("As Ad Ah Ks Kd Kh 2c"))
    #expect(twoTrips.category == .fullHouse)
    #expect(twoTrips.tieBreakRanks == [.ace, .king])
    let threePairs = try HandEvaluator.evaluate(cards("Ks Kd Qs Qd Js Jd 2c"))
    #expect(threePairs.tieBreakRanks == [.king, .queen, .jack])
    let higherSingleton = try HandEvaluator.evaluate(cards("Ks Kd Qs Qd Js Jd Ac"))
    #expect(higherSingleton.tieBreakRanks == [.king, .queen, .ace])
    let wheelFlush = try HandEvaluator.evaluateWithCards(cards("As 2s 3s 4s 5s Kd Qc"))
    #expect(wheelFlush.value.category == .straightFlush)
    #expect(wheelFlush.cards.map(\.rank) == [.five, .four, .three, .two, .ace])
    let sixCard = try HandEvaluator.evaluate(cards("As Ad Ah Ks Kd Kh"))
    #expect(sixCard == twoTrips)
}

// Each row changes one successive comparison position, including every kicker depth.
@Test(arguments: [
    ("Ks Jd 9h 7c 3s", "As Jd 9h 7c 3s"),
    ("As Qd 9h 7c 3s", "As Kd 9h 7c 3s"),
    ("As Kd 8h 7c 3s", "As Kd 9h 7c 3s"),
    ("As Kd 9h 6c 3s", "As Kd 9h 7c 3s"),
    ("As Kd 9h 7c 2s", "As Kd 9h 7c 3s"),
    ("Ks Js 9s 7s 3s", "As Js 9s 7s 3s"),
    ("As Qs 9s 7s 3s", "As Ks 9s 7s 3s"),
    ("As Ks 8s 7s 3s", "As Ks 9s 7s 3s"),
    ("As Ks 9s 6s 3s", "As Ks 9s 7s 3s"),
    ("As Ks 9s 7s 2s", "As Ks 9s 7s 3s"),
    ("Qs Qd Ah 7c 3s", "Ks Kd Ah 7c 3s"),
    ("Ks Kd Qh 7c 3s", "Ks Kd Ah 7c 3s"),
    ("Ks Kd Ah 6c 3s", "Ks Kd Ah 7c 3s"),
    ("Ks Kd Ah 7c 2s", "Ks Kd Ah 7c 3s"),
    ("Qs Qd 8h 8c As", "Ks Kd 8h 8c As"),
    ("Ks Kd 7h 7c As", "Ks Kd 8h 8c As"),
    ("Ks Kd 8h 8c Qs", "Ks Kd 8h 8c As"),
    ("Qs Qd Qh Ac 3s", "Ks Kd Kh Ac 3s"),
    ("Ks Kd Kh Qc 3s", "Ks Kd Kh Ac 3s"),
    ("Ks Kd Kh Ac 2s", "Ks Kd Kh Ac 3s"),
    ("Qs Qd Qh Ac As", "Ks Kd Kh 2c 2s"),
    ("Ks Kd Kh 2c 2s", "Ks Kd Kh 3c 3s"),
    ("Qs Qd Qh Qc As", "Ks Kd Kh Kc 2s"),
    ("Ks Kd Kh Kc 2s", "Ks Kd Kh Kc 3s"),
    ("9s 8d 7h 6c 5s", "Ts 9d 8h 7c 6s"),
    ("9s 8s 7s 6s 5s", "Ts 9s 8s 7s 6s"),
])
func everyComparisonDepth(fixture: (String, String)) throws {
    let weaker = try HandEvaluator.evaluate(cards(fixture.0))
    let stronger = try HandEvaluator.evaluate(cards(fixture.1))
    #expect(weaker.category == stronger.category)
    #expect(weaker < stronger)
    #expect(weaker != stronger)
}

@Test func boardPlaysAndSuitDoesNotBreakTies() throws {
    let board = try cards("As Kd Qh Jc Ts")
    let first = try HandEvaluator.evaluateWithCards(board + cards("2c 3c"))
    let second = try HandEvaluator.evaluateWithCards(board + cards("4d 5d"))
    #expect(first.value == second.value)
    #expect(Set(first.cards) == Set(board))
    #expect(Set(second.cards) == Set(board))
    #expect(Set([first.value, second.value]).count == 1)
    let clubs = try HandEvaluator.evaluate(cards("Ac Kc 9c 7c 3c"))
    let spades = try HandEvaluator.evaluate(cards("As Ks 9s 7s 3s"))
    #expect(clubs == spades)
    #expect(!(clubs < spades))
    #expect(!(spades < clubs))
}

@Test(arguments: [
    "As Kd 9h 7c 3s 2s 4d", "As Ad Kh 7c 3s 2s 4d", "Ks Kd Qs Qd Js Jd 2c",
    "As Ad Ah 7c 3s 2s 4d", "As 2d 3h 4c 5s Kd Qh", "As Js 9s 7s 3s 2s Kd",
    "As Ad Ah Ks Kd Kh 2c", "As Ad Ah Ac 3s Kd Qh", "As Ks Qs Js Ts 9s 8s",
])
func selectedCardsMakeTheValue(fixture: String) throws {
    let input = try cards(fixture)
    let result = try HandEvaluator.evaluateWithCards(input)
    #expect(result.cards.count == PokerRules.cardsPerHand)
    #expect(Set(result.cards).count == PokerRules.cardsPerHand)
    #expect(Set(result.cards).isSubset(of: Set(input)))
    #expect(try HandEvaluator.evaluate(result.cards) == result.value)
    #expect(try HandEvaluator.evaluateWithCards(Array(input.reversed())) == result)
}

@Test func rejectsInvalidHoldings() throws {
    let deck = Deck().cards
    for count in [0, PokerRules.cardsPerHand - 1, PokerRules.maximumEvaluatedCards + 1] {
        #expect(throws: HandEvaluationError.invalidCardCount(count)) {
            try HandEvaluator.evaluate(Array(deck.prefix(count)))
        }
    }
    let repeated = try cards("As As Kd Qh Jc")
    #expect(throws: HandEvaluationError.duplicateCard(Card(rank: .ace, suit: .spades))) {
        try HandEvaluator.evaluate(repeated)
    }
    #expect(throws: HandEvaluationError.self) { try HandEvaluator.evaluateWithCards(repeated) }
}
