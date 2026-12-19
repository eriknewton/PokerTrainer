import Foundation
@testable import PokerCore
import Testing

private struct ExplanationCase: Sendable {
    let label: String
    var hand = "Ks Qc"
    var board = "Kd 8h 3h 5c"
    var seat: Position = .button
    var personality: PlayerPersonality = .solid
    var chance: Double? = 0.8
    var call: Int? = nil
    var potBeforeBet = 80
    var raises = 0
    var facedRaise = false
    var opponents = 1
    var closing = false
    var paid = 0
    var opener: Position = .underTheGun
    let action: PlayerAction
    let rule: CoachRule
    let facts: [String]
}

private let explanationCases: [ExplanationCase] = [
    .init(
        label: "king seven early fold", hand: "Ks 7d", board: "", seat: .underTheGun, chance: nil, call: 2,
        action: .fold, rule: .kickerTrouble,
        facts: ["5 players", "king queen, king jack and king ten", "fold from every seat"]),
    .init(
        label: "king seven early raise", hand: "Ks 7d", board: "", seat: .underTheGun, chance: nil, call: 2,
        action: .raise(to: 5), rule: .kickerTrouble, facts: ["under the gun", "king queen", "second-best pair"]),
    .init(
        label: "weak open call", hand: "Ks 7d", board: "", seat: .underTheGun, chance: nil, call: 2, action: .call,
        rule: .raiseOrFold, facts: ["calling", "fold from every seat"]),
    .init(
        label: "strong open call", hand: "As Qs", board: "", seat: .underTheGun, chance: nil, call: 2, action: .call,
        rule: .raiseOrFold, facts: ["ace queen suited", "every seat", "blinds"]),
    .init(
        label: "standard early raise", hand: "As Qs", board: "", seat: .underTheGun, chance: nil, call: 2,
        action: .raise(to: 5), rule: .raiseOrFold, facts: ["5 chips", "two and a half", "two high cards"]),
    .init(
        label: "standard late raise", hand: "9s 8s", board: "", seat: .cutoff, chance: nil, call: 2,
        action: .raise(to: 5), rule: .raiseOrFold, facts: ["nine eight suited", "straights and flushes"]),
    .init(
        label: "strong early fold", hand: "As Qs", board: "", seat: .underTheGun, chance: nil, call: 2, action: .fold,
        rule: .earlySeatStrongHands, facts: ["5 players", "every seat", "blinds"]),
    .init(
        label: "strong button fold", hand: "As Qs", board: "", chance: nil, call: 2, action: .fold,
        rule: .positionIsPower, facts: ["2 players", "act last"]),
    .init(
        label: "low disconnected fold", hand: "7s 2d", board: "", seat: .hijack, chance: nil, call: 2, action: .fold,
        rule: .earlySeatStrongHands, facts: ["4 players", "low or separated"]),
    .init(
        label: "suited trouble fold", hand: "Ks 7s", board: "", seat: .underTheGun, chance: nil, call: 2, action: .fold,
        rule: .kickerTrouble, facts: ["cutoff", "button", "small blind"]),
    .init(
        label: "raise faced", hand: "Ks Jd", board: "", chance: 0.3, call: 5, raises: 1, action: .fold,
        rule: .callingARaise, facts: ["Otis raised from under the gun", "ace king, ace jack and king queen", "pay 5"]),
    .init(
        label: "raise faced weak hand", hand: "Kc 8d", board: "", chance: 0.3, call: 5, raises: 1, action: .fold,
        rule: .callingARaise, facts: ["Otis raised from under the gun", "pay 5"]),
    .init(
        label: "premium raises again", hand: "As Ad", board: "", chance: 0.8, call: 5, raises: 1,
        action: .raise(to: 15), rule: .premiumsRaiseAgain, facts: ["strongest starting hands", "pay 5"]),
    .init(
        label: "big blind closing", hand: "9s 8s", board: "", seat: .bigBlind, chance: 0.4, call: 3, raises: 1,
        closing: true, paid: 2, opener: .button, action: .call, rule: .blindDiscount,
        facts: ["2 chips in", "only 3 more", "button", "with from the big blind against that raise"]),
    .init(
        label: "turn flush expensive", hand: "Ah Jh", board: "Kh 8h 3c 2s", chance: 0.18, call: 40, action: .call,
        rule: .twoAndFour,
        facts: ["pay 40", "will be 160", "25%", "about 18%", "9 × 2 = 18%", "loses about 11 chips", "22 chips or less"]),
    .init(
        label: "turn flush fold", hand: "Ah Jh", board: "Kh 8h 3c 2s", chance: 0.18, call: 40, action: .fold,
        rule: .twoAndFour, facts: ["9 cards", "25%", "22 chips"]),
    .init(
        label: "river cautious second pair", hand: "9s Td", board: "Kh 9h 3c 4s 2d", personality: .cautious,
        chance: 0.14, call: 40, action: .call, rule: .believeQuietBettors,
        facts: ["about 14%", "9 in 10", "a higher pair, or two pair or better", "loses about 18 chips"]),
    .init(
        label: "good call", hand: "9s Td", board: "Kh 9h 3c 4s 2d", chance: 0.4, call: 40, action: .call,
        rule: .halfPotQuarter, facts: ["wins about 24 chips", "more than 160 chips"]),
    .init(
        label: "costly fold", hand: "9s Td", board: "Kh 9h 3c 4s 2d", chance: 0.4, call: 40, action: .fold,
        rule: .halfPotQuarter, facts: ["wins about 24 chips, so folding gives those up"]),
    .init(
        label: "late raise single pair", hand: "9s Td", board: "Kh 9h 3c 4s 2d", chance: 0.14, call: 40,
        facedRaise: true, action: .fold, rule: .onePairVersusRaise, facts: ["25%", "about 14%"]),
    .init(
        label: "pay bluffer", personality: .aggressive, chance: 0.6, call: 40, action: .call, rule: .payOffBluffers,
        facts: ["about 60%", "wins about 56 chips"]),
    .init(
        label: "value versus caller", personality: .callsALot, action: .bet(53), rule: .bigAgainstCallers,
        facts: ["top pair", "hands Marla usually plays", "53 chips", "28%", "9 completing cards", "18%"]),
    .init(
        label: "value baseline", action: .bet(53), rule: .betWhenWorseCalls,
        facts: ["behind yours", "weaker hands and draws"]),
    .init(
        label: "value checked", action: .check, rule: .betWhenWorseCalls, facts: ["free next card", "9 unseen cards"]),
    .init(
        label: "wet size", action: .bet(80), rule: .wetBigDrySmall, facts: ["2 hearts", "flush draws", "33%", "18%"]),
    .init(
        label: "dry size", board: "Kd 8h 3s", action: .bet(80), rule: .wetBigDrySmall,
        facts: ["no flush or straight draws"]),
    .init(
        label: "bluff caller", hand: "7s 6c", board: "Kd 8h 3s 2c", personality: .callsALot, chance: 0.1,
        action: .bet(53), rule: .neverBluffACaller, facts: ["Marla rarely folds", "no pair"]),
    .init(
        label: "bluff several", hand: "7s 6c", board: "Kd 8h 3s 2c", chance: 0.1, opponents: 3, action: .bet(53),
        rule: .oneOpponentToBluff, facts: ["all 3 opponents"]),
    .init(
        label: "medium check", hand: "8s Qc", chance: 0.5, action: .check, rule: .betWhenWorseCalls,
        facts: ["behind yours", "ahead of yours", "Checking keeps"]),
]

private func explanationSpot(_ item: ExplanationCase) throws -> CoachSpot {
    func cards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
    let hand = cards(item.hand)
    let board = cards(item.board)
    let preflop = board.isEmpty
    let positions: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind, .bigBlind]
    let human = preflop ? positions.firstIndex(of: item.seat)! : 0
    let count = preflop ? positions.count : item.opponents + 1
    // The raiser sits in the seat the case names, so the table and the opponent record agree as they do in a real hand.
    let villain =
        preflop
        ? (item.raises > 0 && item.opener != item.seat ? positions.firstIndex(of: item.opener)! : (human + 1) % count)
        : 1
    let pot = item.potBeforeBet + (item.call ?? 0)
    let heroContribution = item.potBeforeBet / 2
    let stack = 500
    let name = item.personality == .callsALot ? "Marla" : "Otis"
    let seats = (0..<count).map { seat in
        SeatSnapshot(
            playerID: "\(seat)", displayName: seat == human ? "You" : name, stack: stack,
            position: preflop ? positions[seat] : seat == human ? .button : .bigBlind,
            folded: false, isAllIn: false,
            streetBet: seat == human ? item.paid : seat == villain ? item.paid + (item.call ?? 0) : 0,
            totalContribution: seat == human ? heroContribution : seat == villain ? pot - heroContribution : 0,
            holeCards: seat == human ? hand : [])
    }
    let state: HandState = preflop ? .preflop : board.count == 3 ? .flop : board.count == 4 ? .turn : .river
    let context = try PolicyContext(
        snapshot: .init(
            state: state, seats: seats, button: preflop ? 3 : 0, board: board, potTotal: pot, actingSeat: human),
        legalActions: .init(
            canFold: true, canCheck: item.call == nil, callAmount: item.call,
            betRange: item.call == nil && !preflop ? 2...stack : nil,
            raiseRange: item.call != nil || preflop ? max(4, (item.call ?? 2) * 2)...stack : nil), bigBlind: 2)
    var spot = CoachSpot(
        context: context, chanceToWin: item.chance, estimatedOpponentCount: item.opponents,
        assumption: "Against the hands \(name) \(item.call == nil ? "usually plays" : "would bet this way").",
        opponents: (0..<count).filter { $0 != human }.map {
            .init(
                seat: $0, name: name, personality: item.personality,
                position: $0 == villain && item.raises > 0 ? item.opener : seats[$0].position)
        },
        bettorSeat: item.call == nil ? nil : villain, firstPreflopRaiser: item.raises > 0 ? villain : nil,
        preflopRaiseCount: item.raises, closingAction: item.closing, facedRaise: item.facedRaise)
    if board.count == 5 && item.hand == "9s Td" {
        spot.opponentHands = .weighted([
            .init(cards: cards("Kc Qd"), weight: 0.60), .init(cards: cards("3d 3s"), weight: 0.26),
            .init(cards: cards("Qc Jd"), weight: 0.14),
        ])
    }
    return spot
}

private func scan(_ grade: CoachGrade) {
    #expect((2...4).contains(grade.why.count))
    #expect(Set(grade.why).count == grade.why.count)
    #expect(!grade.why.contains(grade.baseline.reason))
    let strings = grade.why + [grade.whatWouldChangeIt, grade.rule.title, grade.rule.detail].compactMap { $0 }
    for text in strings {
        #expect(text.hasSuffix("."), "Missing full stop: \(text)")
        for banned in [
            "equity", "pot odds", "outs", "solver", "optimal", "gto", "range", "ev", "dominated", "spr", "c-bet",
            "3-bet", "you's", "a ace", "a eight",
        ] {
            #expect(
                text.range(
                    of: "\\b" + NSRegularExpression.escapedPattern(for: banned) + "\\b",
                    options: [.regularExpression, .caseInsensitive]) == nil, "Banned wording: \(text)")
        }
        #expect(!text.contains("  ") && !text.contains("!") && !text.contains("You should have"))
    }
}

@Test(arguments: explanationCases) private func authoredExplanations(item: ExplanationCase) throws {
    let spot = try explanationSpot(item)
    let grade = CoachGrader.grade(spot: spot, played: item.action)
    scan(grade)
    #expect(grade.rule.id == item.rule.id, "\(item.label)")
    let text = (grade.why + [grade.whatWouldChangeIt].compactMap { $0 }).joined(separator: " ")
    for fact in item.facts {
        #expect(text.lowercased().contains(fact.lowercased()), "\(item.label): missing \(fact) in \(text)")
    }
    if ["king seven early fold", "turn flush expensive", "value versus caller"].contains(item.label) {
        print(
            "SAMPLE \(item.label)\n\(grade.why.joined(separator: "\n"))\nWhat would change it: \(grade.whatWouldChangeIt ?? "Not applicable.")\nRULE: \(grade.rule.title)\n\(grade.rule.detail)\nEND SAMPLE"
        )
    }
}

@Test private func callArithmeticAndCounterfactuals() throws {
    for item in explanationCases where item.call != nil && !item.board.isEmpty {
        let spot = try explanationSpot(item)
        let facts = CoachCallFacts(spot: try explanationSpot(item))
        #expect(facts.call + facts.potBeforeCall == facts.potAfterCall)
        if let chance = spot.chanceToWin {
            let expected = chance * Double(item.potBeforeBet + item.call!) - (1 - chance) * Double(item.call!)
            #expect(abs(facts.averageChips! - expected) < 1)
            if let boundary = facts.largestPayingBet {
                let price = Double(boundary) / Double(item.potBeforeBet + boundary * 2)
                #expect(abs(price - chance) < 0.01)
            }
        }
        if item.facedRaise { #expect(facts.largestPayingBet == nil) }
    }
}

@Test private func ruleLibraryAndChanceHonesty() {
    #expect(Set(CoachRule.allCases.map(\.id)).count == CoachRule.allCases.count)
    for rule in CoachRule.allCases {
        #expect(rule.title.count <= 70 && rule.title.hasSuffix("."))
        #expect(CoachHabit.allCases.contains(rule.habit))
    }
    #expect(ChanceWording.chance(0) == "under 5%")
    #expect(ChanceWording.chance(1) == "over 95%")
    #expect(ChanceWording.chance(0.05) == "5%")
    #expect(ChanceWording.chance(0.95) == "95%")
}

@Test private func fiveHundredSimulatedDecisionExplanations() throws {
    let requiredDecisions = 500
    let sampleCount = 16
    let stack = 200
    var random = SeededGenerator(seed: 10010)
    var engine = try TableEngine(
        players: (0..<TableRules.trainerSeats).map { .init(id: "\($0)", displayName: "Player \($0)", stack: stack) },
        configuration: .init(smallBlind: 1, bigBlind: 2, startingStack: stack))
    var graded = 0
    while graded < requiredDecisions {
        if engine.snapshot().seats[engine.humanSeat].stack == 0 { try engine.topUpHuman() }
        try engine.startHand(using: &random)
        var raises: [Int] = []
        while engine.state != .complete && graded < requiredDecisions {
            guard let actor = engine.actingSeat else {
                try engine.advance()
                continue
            }
            let context = try engine.policyContext()
            let opponents = context.seats.indices.filter { $0 != actor && !context.seats[$0].folded }.map {
                CoachOpponent(
                    seat: $0, name: "Player \($0)",
                    personality: PlayerPersonality.allCases[$0 % PlayerPersonality.allCases.count],
                    position: context.seats[$0].position)
            }
            let assumptions = opponents.map {
                EquityOpponent.range(
                    RuleBasedPolicy(personality: $0.personality, skill: .regular).playingRange(for: $0.position))
            }
            let chance = try? EquityCalculator.calculate(
                hero: context.holeCards, board: context.board, opponents: assumptions,
                sampleCount: sampleCount, exactThreshold: 0, using: &random
            ).equity
            let spot = CoachSpot(
                context: context, chanceToWin: chance, estimatedOpponentCount: opponents.count,
                assumption: "Against the hands the remaining players usually play.", opponents: opponents,
                firstPreflopRaiser: raises.first, preflopRaiseCount: raises.count)
            let legal = context.legalActions
            var actions: [PlayerAction] = [legal.canCheck ? .check : .call]
            if legal.canFold { actions.append(.fold) }
            if let bet = legal.betRange { actions.append(.bet(bet.lowerBound)) }
            if let raise = legal.raiseRange { actions.append(.raise(to: raise.lowerBound)) }
            // Favor continuing, so the scan reaches every street as well as opening decisions.
            let continuing = Int.random(in: 0..<4, using: &random) != 0
            let action = continuing ? actions[0] : actions.randomElement(using: &random)!
            scan(CoachGrader.grade(spot: spot, played: action))
            graded += 1
            if context.state == .preflop, case .raise = action { raises.append(actor) }
            try engine.apply(action, by: actor)
        }
    }
    #expect(graded == requiredDecisions)
    print("COACH WORDING SCAN: \(graded) simulated decisions.")
}
