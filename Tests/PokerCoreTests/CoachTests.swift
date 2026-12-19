import Foundation
@testable import PokerCore
import Testing

private struct CoachCase: Sendable {
    let name: String
    var hand = "Ks Js"
    var board = "Kd 8s 3c"
    var position: Position = .button
    var personality: PlayerPersonality = .solid
    var chance: Double? = 0.80
    var call: Int? = nil
    var pot = 100
    var raises = 0
    var limpers = 0
    var opponents = 1
    var closing = false
    var timeout = false
    var stack = 200
    let action: PlayerAction
    let verdict: CoachVerdict
    var baseline: PlayerAction? = nil
    var adjustment: PlayerAction? = nil
    var contains = ""
}

// The supplied chance already stands for the chance against the hands that player would bet,
// so no style cushion applies: a call well below the price is costly whoever bets, and
// within five points of the price (CoachThresholds.closeMargin) either choice is reasonable.
private let coachCases: [CoachCase] = [
    .init(
        name: "weak early raise", hand: "7s 2d", board: "", position: .underTheGun, chance: nil, call: 2,
        action: .raise(to: 5), verdict: .costly, contains: "starting hand"),
    .init(
        name: "weak early fold", hand: "7s 2d", board: "", position: .underTheGun, chance: nil, call: 2, action: .fold,
        verdict: .wellPlayed),
    .init(
        name: "premium opens", hand: "As Ad", board: "", position: .underTheGun, chance: nil, call: 2,
        action: .raise(to: 5), verdict: .wellPlayed),
    .init(
        name: "big blind free", hand: "7s 2d", board: "", position: .bigBlind, chance: nil, action: .check,
        verdict: .wellPlayed),
    .init(
        name: "blind premium raise", hand: "As Ad", board: "", position: .bigBlind, chance: nil, limpers: 1,
        action: .raise(to: 7), verdict: .wellPlayed),
    .init(
        name: "smaller open is the same play", hand: "As Ad", board: "", position: .underTheGun, chance: nil, call: 2,
        action: .raise(to: 4), verdict: .wellPlayed),
    .init(
        name: "pot-sized open is reasonable", hand: "As Ad", board: "", position: .underTheGun, chance: nil, call: 2,
        action: .raise(to: 9), verdict: .reasonable),
    .init(
        name: "all-in open risks too much", hand: "As Qs", board: "", position: .underTheGun, chance: nil, call: 2,
        action: .raise(to: 200), verdict: .costly),
    .init(
        name: "weak hand stays a fold against a wild raise", hand: "7s 2d", board: "", personality: .wild, chance: 0.36,
        call: 4, raises: 1, action: .call, verdict: .costly),
    .init(name: "strong hand may bet the pot", chance: 0.70, action: .bet(100), verdict: .reasonable),
    .init(name: "strong hand overbet risks too much", chance: 0.70, action: .bet(200), verdict: .costly),
    .init(name: "medium hand half-pot bet is reasonable", chance: 0.50, action: .bet(50), verdict: .reasonable),
    .init(name: "medium hand pot bet is costly", chance: 0.50, action: .bet(100), verdict: .costly),
    .init(name: "strong hand may raise a bet", chance: 0.70, call: 50, action: .raise(to: 150), verdict: .reasonable),
    .init(
        name: "raise callers", hand: "As Qs", board: "", chance: nil, call: 2, limpers: 2, action: .raise(to: 9),
        verdict: .wellPlayed, contains: "each caller"),
    .init(
        name: "cheap blind complete", hand: "Ks 2s", board: "", position: .smallBlind, chance: nil, call: 1, limpers: 1,
        action: .call, verdict: .wellPlayed),
    .init(
        name: "fold weak limped hand", hand: "7s 2d", board: "", chance: nil, call: 2, limpers: 1, action: .fold,
        verdict: .wellPlayed),
    .init(
        name: "reraise premium", hand: "As Ad", board: "", call: 6, raises: 1, action: .raise(to: 18),
        verdict: .wellPlayed),
    .init(
        name: "call standard defender", hand: "Js Jd", board: "", chance: 0.6, call: 6, raises: 1, action: .call,
        verdict: .wellPlayed),
    .init(
        name: "fold against first raise", hand: "7s 2d", board: "", chance: 0.3, call: 6, raises: 1, action: .fold,
        verdict: .wellPlayed),
    .init(
        name: "sometimes reraise", hand: "As 5s", board: "", chance: 0.4, call: 6, raises: 1, action: .raise(to: 18),
        verdict: .wellPlayed, contains: "sometimes"),
    .init(
        name: "sometimes fold", hand: "As 5s", board: "", chance: 0.4, call: 6, raises: 1, action: .fold,
        verdict: .reasonable),
    .init(
        name: "blind closes", hand: "9s 8s", board: "", position: .bigBlind, chance: 0.4, call: 6, raises: 1,
        closing: true, action: .call, verdict: .wellPlayed, contains: "close the action"),
    .init(
        name: "premium repeated raise", hand: "Ks Kd", board: "", chance: 0.7, call: 30, raises: 2,
        action: .raise(to: 90), verdict: .wellPlayed),
    .init(
        name: "fold repeated raise short chance", hand: "As Js", board: "", chance: 0.1, call: 50, raises: 2,
        action: .fold, verdict: .wellPlayed),
    .init(
        name: "continue repeated raise priced in", hand: "As Qs", board: "", chance: 0.5, call: 30, raises: 2,
        action: .call, verdict: .wellPlayed),
    // Seen in the simulator: queen seven in the small blind against a raise and a re-raise was
    // approved as a call because its chance beat the price.
    .init(
        name: "weak hand folds to a raise and a re-raise", hand: "Qc 7h", board: "", position: .smallBlind,
        personality: .wild, chance: 0.49, call: 9, raises: 2, action: .call, verdict: .costly,
        contains: "folds to two"),
    .init(
        name: "weak hand folded to a raise and a re-raise", hand: "Qc 7h", board: "", position: .smallBlind,
        personality: .wild, chance: 0.49, call: 9, raises: 2, action: .fold, verdict: .wellPlayed),
    .init(
        name: "dry small value", personality: .callsALot, pot: 11, action: .bet(4), verdict: .wellPlayed,
        baseline: .bet(4), adjustment: .bet(7)),
    .init(
        name: "caller larger value", personality: .callsALot, pot: 11, action: .bet(7), verdict: .wellPlayed,
        adjustment: .bet(7)),
    .init(
        name: "wet board value", board: "Kd 8s 3s", action: .bet(67), verdict: .wellPlayed,
        contains: "drawing hands pay"),
    .init(name: "medium check", chance: 0.5, action: .check, verdict: .wellPlayed),
    .init(name: "medium small", chance: 0.5, action: .bet(33), verdict: .reasonable),
    .init(name: "weak check", chance: 0.15, action: .check, verdict: .wellPlayed),
    .init(name: "single bluff", chance: 0.15, action: .bet(33), verdict: .reasonable),
    .init(name: "multi bluff", chance: 0.15, opponents: 2, action: .bet(33), verdict: .costly),
    .init(
        name: "multi costly raise is not necessarily a bluff", chance: 0.5, call: 50, opponents: 2,
        action: .raise(to: 150), verdict: .costly),
    .init(
        name: "multi threshold", chance: 0.65, opponents: 3, action: .check, verdict: .wellPlayed,
        contains: "stronger hand"),
    .init(name: "call above price", chance: 0.6, call: 50, action: .call, verdict: .wellPlayed),
    .init(name: "fold above price", chance: 0.6, call: 50, action: .fold, verdict: .costly),
    .init(name: "call too low", chance: 0.25, call: 50, action: .call, verdict: .costly),
    .init(name: "wild wider call", personality: .wild, chance: 0.25, call: 50, action: .call, verdict: .costly),
    .init(
        name: "aggressive wider call", personality: .aggressive, chance: 0.30, call: 50, action: .call,
        verdict: .reasonable),
    .init(name: "close call", chance: 1.0 / 3.0, call: 50, action: .call, verdict: .reasonable),
    .init(name: "close fold", chance: 1.0 / 3.0, call: 50, action: .fold, verdict: .reasonable),
    .init(name: "very strong raise", chance: 0.9, call: 50, action: .raise(to: 150), verdict: .wellPlayed),
    .init(name: "very strong call", chance: 0.9, call: 50, action: .call, verdict: .reasonable),
    .init(
        name: "draw explanation", hand: "As Js", board: "Ks 8s 3c", chance: 0.4, call: 50, action: .call,
        verdict: .wellPlayed, contains: "9 cards that complete"),
    .init(
        name: "river no draw", board: "Kd 8s 3c 4s 2d", chance: 0.6, call: 50, action: .call, verdict: .wellPlayed,
        contains: "no more cards"),
    .init(
        name: "river value", board: "Kd 8s 3c 4s 2d", chance: 0.8, action: .bet(67), verdict: .wellPlayed,
        contains: "no more cards"),
    .init(
        name: "river value overbet", board: "Kd 8s 3c 4s 2d", chance: 0.85, action: .bet(150), verdict: .reasonable,
        contains: "no more cards"),
    .init(
        name: "river moderate value small", board: "Kd 8s 3c 4s 2d", chance: 0.65, action: .bet(33),
        verdict: .wellPlayed,
        contains: "no more cards"),
    .init(
        name: "dry rainbow K-9-2 small bet", board: "Kd 9s 2c", chance: 0.8, action: .bet(33), verdict: .wellPlayed,
        contains: "dry board"),
    .init(
        name: "never bluff calling station", personality: .callsALot, chance: 0.15, action: .bet(33), verdict: .costly),
    .init(
        name: "never bluff wild player", personality: .wild, chance: 0.15, action: .bet(33), verdict: .costly),
    .init(
        name: "big blind isolates strong pair over limper", hand: "Js Jd", board: "", position: .bigBlind,
        chance: nil, limpers: 1, action: .raise(to: 7), verdict: .wellPlayed),
    .init(name: "caller thin value", personality: .callsALot, chance: 0.55, action: .bet(67), verdict: .wellPlayed),
    .init(
        name: "caller marginal fold", personality: .callsALot, chance: 0.37, call: 50, action: .fold,
        verdict: .reasonable),
    .init(name: "cautious small bluff", personality: .cautious, chance: 0.1, action: .bet(33), verdict: .wellPlayed),
    .init(
        name: "cautious large bet fold", personality: .cautious, chance: 0.37, call: 50, action: .fold,
        verdict: .reasonable),
    .init(
        name: "cautious blind steal", hand: "Ks 2s", board: "", position: .cutoff, personality: .cautious, chance: nil,
        call: 2, action: .raise(to: 5), verdict: .wellPlayed),
    .init(name: "aggressive trap", personality: .aggressive, action: .check, verdict: .wellPlayed),
    .init(name: "wild value large", personality: .wild, action: .bet(100), verdict: .wellPlayed),
    .init(name: "wild wait", personality: .wild, chance: 0.3, action: .check, verdict: .wellPlayed),
    .init(name: "timeout", timeout: true, action: .bet(33), verdict: .reasonable),
    .init(name: "short all in", stack: 1, action: .bet(1), verdict: .wellPlayed),
]

private func authoredSpot(_ sample: CoachCase) throws -> CoachSpot {
    func cards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
    let board = cards(sample.board)
    let hand = cards(sample.hand)
    let preflop = board.isEmpty
    let heroPaid = max(0, (sample.pot - (sample.call ?? 0)) / 2)
    let seats = (0...sample.opponents).map { seat in
        SeatSnapshot(
            playerID: "\(seat)", displayName: seat == 0 ? "You" : "Marla", stack: sample.stack,
            position: seat == 0 ? sample.position : .button, folded: false, isAllIn: false,
            streetBet: seat == 0 ? 0 : sample.call ?? (preflop ? 2 : 0),
            totalContribution: seat == 0 ? heroPaid : (sample.pot - heroPaid) / sample.opponents,
            holeCards: seat == 0 ? hand : [])
    }
    let hasRaise = preflop || sample.call != nil
    let minimum = min(sample.stack, max(2, (sample.call ?? 2) * 2))
    let legal = LegalActions(
        canFold: true, canCheck: sample.call == nil, callAmount: sample.call,
        betRange: hasRaise ? nil : min(2, sample.stack)...sample.stack,
        raiseRange: hasRaise ? minimum...sample.stack : nil)
    let context = try PolicyContext(
        snapshot: .init(
            state: preflop ? .preflop : board.count == 5 ? .river : .flop,
            seats: seats, button: 0, board: board, potTotal: sample.pot, actingSeat: 0), legalActions: legal,
        bigBlind: 2)
    return CoachSpot(
        context: context, chanceToWin: sample.chance,
        estimatedOpponentCount: sample.chance == nil ? 0 : sample.opponents,
        assumption: sample.opponents == 1
            ? "Against the hands Marla usually plays." : "Against the hands Marla and the other players usually play.",
        opponents: (1...sample.opponents).map {
            .init(seat: $0, name: $0 == 1 ? "Marla" : "Ines", personality: sample.personality, position: .button)
        },
        bettorSeat: sample.call == nil ? nil : 1, firstPreflopRaiser: sample.raises > 0 ? 1 : nil,
        preflopRaiseCount: sample.raises, limperCount: sample.limpers, closingAction: sample.closing,
        timedOut: sample.timeout)
}

@Test(arguments: coachCases) private func authoredCoachRules(sample: CoachCase) throws {
    let spot = try authoredSpot(sample)
    let grade = CoachGrader.grade(spot: spot, played: sample.action)
    #expect(
        grade.verdict == sample.verdict,
        "\(sample.name): \(grade.headline); \(grade.baseline.title); \(grade.adjustment.title)")
    if let best = sample.baseline { #expect(grade.baseline.best.action == best) }
    if let best = sample.adjustment { #expect(grade.adjustment.best.action == best) }
    if !sample.contains.isEmpty { #expect(grade.baseline.reason.contains(sample.contains)) }
    #expect(grade.chanceToWin == sample.chance)
    #expect(grade.assumption == spot.assumption)
    #expect(grade.options.filter(\.isPlayedAction).count == 1)
    for row in grade.options { #expect(spot.context.legalActions.contains(row.option.action)) }
    #expect(spot.context.legalActions.contains(grade.baseline.best.action))
    #expect(spot.context.legalActions.contains(grade.adjustment.best.action))
    let strings =
        [
            grade.headline, grade.strength, grade.baseline.title, grade.baseline.reason,
            grade.adjustment.title, grade.adjustment.reason, grade.lesson, grade.assumption,
        ] + grade.options.flatMap { [$0.option.label] + $0.tags }
    for text in strings {
        for banned in [
            "solver", "optimal", "gto", "equity", "pot odds", "outs", "computed play", "balanced play", "you's", "  ",
        ] {
            #expect(!text.lowercased().contains(banned), "\(sample.name): \(text)")
        }
    }
    if spot.context.state == .river {
        #expect(!strings.joined().lowercased().contains("draw"))
    }
    if sample.name == "multi costly raise is not necessarily a bluff" {
        #expect(!grade.options.filter(\.isPlayedAction).flatMap(\.tags).joined().contains("Bluffs"))
    }
    if sample.timeout { #expect(grade.headline.hasPrefix("Time ran out")) }
    if sample.name == "caller larger value" {
        #expect(grade.adjustment.reason.contains("Your size was the better play"))
    }
    if sample.name == "weak early raise" { #expect(grade.lesson.lowercased().contains("starting hands")) }
    let repeated = CoachGrader.grade(spot: spot, played: sample.action)
    #expect(repeated.headline == grade.headline && repeated.verdict == grade.verdict)
}

@Test private func coachOpponentSelectionUsesPublicActionPriority() throws {
    let original = try authoredSpot(.init(name: "selection", opponents: 3, action: .check, verdict: .wellPlayed))
    func spot(bettor: Int? = nil, last: Int? = nil) -> CoachSpot {
        .init(
            context: original.context, chanceToWin: 0.8, estimatedOpponentCount: 3, assumption: original.assumption,
            opponents: original.opponents.reversed(), bettorSeat: bettor, lastAggressorSeat: last)
    }
    #expect(spot(bettor: 3, last: 2).relevantOpponent?.seat == 3)
    #expect(spot(last: 2).relevantOpponent?.seat == 2)
    #expect(spot(last: 0).relevantOpponent?.seat == 1)
    #expect(spot().relevantOpponent?.seat == 1)
}

@Test private func partialOpeningWeightMakesRaisingAndFoldingFineWithoutChangingPublishedDefaults() throws {
    let spot = try authoredSpot(
        .init(
            name: "partial opening", hand: "As 5s", board: "", position: .underTheGun,
            chance: nil, call: 2, action: .raise(to: 5), verdict: .wellPlayed))
    // Existing opening charts contain full/zero weights. Exercise partial-weight support with an authored chart.
    let chart = try HandRange("A5s:0.5")
    let raise = CoachGrader.grade(spot: spot, played: .raise(to: 5), openingRange: chart)
    let fold = CoachGrader.grade(spot: spot, played: .fold, openingRange: chart)
    #expect(raise.verdict == .wellPlayed)
    #expect(fold.verdict == .reasonable)
    #expect(raise.baseline.reason.contains("sometimes"))
    #expect(StandardRanges.opening(for: .underTheGun)[HandClass("A5s")!] == 1)
}

@Test func callerTurnRaiseMakesWeakTopPairCallCostly() throws {
    func cards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
    let board = cards("Kc 9h 7d 4s")
    let hero = cards("Ks 3c")
    let seed: UInt64 = 91
    let previousPot = 90
    let bet = 60
    let raiseTotal = 180
    let stack = 1_000
    let bigBlind = 2
    let samples = 20_000
    func context(actor: Int, raised: Bool) throws -> PolicyContext {
        let bets = [bet, raised ? raiseTotal : 0]
        let seats = bets.indices.map { seat in
            SeatSnapshot(
                playerID: "\(seat)", displayName: seat == 0 ? "You" : "Marla",
                stack: stack - bets[seat], position: seat == 0 ? .button : .bigBlind,
                folded: false, isAllIn: false, streetBet: bets[seat],
                totalContribution: previousPot / PokerRules.holeCards + bets[seat],
                holeCards: seat == actor ? (seat == 0 ? hero : cards("As Ad")) : [])
        }
        let call = raised ? raiseTotal - bet : bet
        return try PolicyContext(
            snapshot: .init(
                state: .turn, seats: seats, button: 0, board: board,
                potTotal: previousPot + bets.reduce(0, +), actingSeat: actor),
            legalActions: .init(
                canFold: true, canCheck: false, callAmount: call, betRange: nil,
                raiseRange: (raised ? raiseTotal + call : bet * 2)...stack), bigBlind: bigBlind)
    }
    let observation = try context(actor: 1, raised: false)
    let result = try RuleBasedPolicy(personality: .callsALot, skill: .beginner).bettingRange(
        for: .bigBlind,
        context: observation, action: .raise(to: raiseTotal), excluding: hero, seed: seed)
    #expect(!result.usedFallback)
    var random = SeededGenerator(seed: seed)
    let chance = try EquityCalculator.calculate(
        hero: hero, board: board, opponents: [result.opponent],
        sampleCount: samples, exactThreshold: 0, using: &random
    ).equity
    let spot = CoachSpot(
        context: try context(actor: 0, raised: true), chanceToWin: chance,
        estimatedOpponentCount: 1, assumption: result.assumption(name: "Marla"),
        opponents: [.init(seat: 1, name: "Marla", personality: .callsALot, position: .bigBlind)],
        bettorSeat: 1, opponentHands: result.opponent, facedRaise: true)
    let grade = CoachGrader.grade(spot: spot, played: .call)
    let facts = CoachCallFacts(spot: spot)
    print(
        "COACH caller turn raise: chance \(chance), price \(facts.price), average chips \(facts.averageChips!), verdict \(grade.verdict), rule \(grade.rule)"
    )
    #expect(grade.verdict == .costly)
    #expect([CoachRule.onePairVersusRaise, .believeQuietBettors].contains(grade.rule))
    #expect(grade.adjustment.reason.contains("raises only with strong hands"))
    let strings =
        grade.why + [
            grade.headline, grade.strength, grade.baseline.title, grade.baseline.reason,
            grade.adjustment.title, grade.adjustment.reason, grade.lesson, grade.assumption, grade.rule.title,
            grade.rule.detail, grade.whatWouldChangeIt ?? "",
        ] + grade.options.flatMap { [$0.option.label] + $0.tags }
    for text in strings {
        #expect(
            text.range(
                of: #"\b(solver|optimal|GTO|equity|pot odds|outs|range|EV|dominated)\b"#,
                options: [.regularExpression, .caseInsensitive]) == nil)
    }
}

@Test func quietBettorRuleIncludesCallerRaisesButNotCallerSmallBets() throws {
    for personality in [PlayerPersonality.callsALot, .cautious] {
        for facedRaise in [true, false] {
            var spot = try authoredSpot(
                .init(
                    name: "quiet signal", hand: "As Qd", board: "Kc 9h 7d",
                    personality: personality, chance: 0.05, call: 10, action: .call, verdict: .costly))
            spot.facedRaise = facedRaise
            let grade = CoachGrader.grade(spot: spot, played: .call)
            #expect((grade.rule == .believeQuietBettors) == (personality == .cautious || facedRaise))
            #expect(
                grade.adjustment.reason.contains("raises only with strong hands")
                    == (personality == .callsALot && facedRaise))
        }
    }
}

// The readout shown before a decision takes its conclusion from `callGuidance`. Whatever it says about
// a call must agree with the grade the coach then gives a call and a fold in the same spot.
@Test(arguments: coachCases) private func readoutGuidanceAgreesWithTheGrade(sample: CoachCase) throws {
    let spot = try authoredSpot(sample)
    guard let guidance = CoachGrader.callGuidance(spot: spot) else {
        // Silent only with nothing to call, or with a chance comparison and no chance to compare.
        #expect(sample.call == nil || sample.chance == nil, "\(sample.name)")
        return
    }
    let callCostly = CoachGrader.grade(spot: spot, played: .call).verdict == .costly
    let foldCostly = CoachGrader.grade(spot: spot, played: .fold).verdict == .costly
    switch guidance.play {
    case .call: #expect(!callCostly && foldCostly, "\(sample.name)")
    case .either: #expect(!callCostly && !foldCostly, "\(sample.name)")
    case .fold: #expect(callCostly && !foldCostly, "\(sample.name)")
    case .raise: #expect(callCostly && foldCostly, "\(sample.name)")
    }
}

// The spot that showed the disagreement: ten nine of different suits in the small blind against a
// cutoff raise, with a chance to win (48%) well above the price (36%). The charts fold it, so the
// readout must say fold and say that the reason is the starting hand, not the price.
@Test func readoutFoldsAWeakStartingHandEvenAtAGoodPrice() throws {
    let sample = CoachCase(
        name: "ten nine offsuit, small blind, facing a raise", hand: "9c Td", board: "", position: .smallBlind,
        personality: .wild, chance: 0.48, call: 5, pot: 9, raises: 1, action: .call, verdict: .costly)
    let spot = try authoredSpot(sample)
    #expect(CoachGrader.grade(spot: spot, played: .call).verdict == .costly)
    #expect(CoachGrader.callGuidance(spot: spot) == CallGuidance(play: .fold, fromStartingHands: true))
}

// After the flop the same numbers are a plain chance-against-price call.
@Test func readoutCallsWhenChanceBeatsThePriceAfterTheFlop() throws {
    let sample = CoachCase(
        name: "flop call", hand: "9c Td", board: "Kd 8s 3c", chance: 0.48, call: 5, pot: 9, action: .call,
        verdict: .wellPlayed)
    let spot = try authoredSpot(sample)
    let grade = CoachGrader.grade(spot: spot, played: .call)
    #expect(grade.verdict == .wellPlayed)
    #expect(CoachGrader.callGuidance(spot: spot) == CallGuidance(play: .call, fromStartingHands: false))
}

@Test func shortStackTournamentFacingRaiseReshovesOrFolds() throws {
    func cards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
    let seats = [
        SeatSnapshot(
            playerID: "0", displayName: "You", stack: 180, position: .bigBlind, folded: false, isAllIn: false,
            streetBet: 20, totalContribution: 20, holeCards: cards("Ac Jd")),
        SeatSnapshot(
            playerID: "1", displayName: "Marla", stack: 750, position: .button, folded: false, isAllIn: false,
            streetBet: 50, totalContribution: 50, holeCards: []),
    ]
    let legal = LegalActions(
        canFold: true, canCheck: false, callAmount: 30, betRange: nil, raiseRange: 80...200)
    let context = try PolicyContext(
        snapshot: .init(state: .preflop, seats: seats, button: 1, board: [], potTotal: 70, actingSeat: 0),
        legalActions: legal, bigBlind: 20, tournament: true)
    let spot = CoachSpot(
        context: context, chanceToWin: 0.55, estimatedOpponentCount: 1, assumption: "Against Marla's opens.",
        opponents: [.init(seat: 1, name: "Marla", personality: .solid, position: .button)],
        bettorSeat: 1, firstPreflopRaiser: 1, preflopRaiseCount: 1, limperCount: 0, closingAction: true)
    #expect(CoachGrader.isShortStackFacingRaise(spot))
    let shoveGrade = CoachGrader.grade(spot: spot, played: .raise(to: 200))
    #expect(shoveGrade.verdict == .wellPlayed)
    let minRaiseGrade = CoachGrader.grade(spot: spot, played: .raise(to: 90))
    #expect(minRaiseGrade.verdict == .costly)
}
