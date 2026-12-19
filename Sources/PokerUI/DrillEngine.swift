import PokerCore

/// Practice drills with stable persistence identifiers.
public enum DrillKind: String, CaseIterable, Sendable, Identifiable {
    case price, chance, call, preflop, shortStack, postflop, river, mistakes
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .price: "Price to call"
        case .chance: "Chance to win"
        case .call: "Call or fold"
        case .preflop: "Starting hand spots"
        case .shortStack: "Short-stack tournament"
        case .postflop: "Flop betting"
        case .river: "River decisions"
        case .mistakes: "Replay your mistakes"
        }
    }
    public var subtitle: String {
        switch self {
        case .price: "How often you must win for a call to pay."
        case .chance: "Read your hand against realistic opponent hands."
        case .call: "Put the two numbers together."
        case .preflop: "Raise, call, reraise, or fold by seat."
        case .shortStack: "Go all-in or fold when blinds are high."
        case .postflop: "When to bet first on wet and dry boards."
        case .river: "Tough river bets, calls, and bluffs."
        case .mistakes: "Try your recent costly hands again."
        }
    }
    /// Best drill to practice a specific coaching rule.
    public static func recommended(for rule: CoachRule) -> DrillKind {
        switch rule {
        case .earlySeatStrongHands, .kickerTrouble, .raiseOrFold, .positionIsPower, .callingARaise,
            .premiumsRaiseAgain, .blindDiscount:
            .preflop
        case .allInOrFold: .shortStack
        case .halfPotQuarter: .price
        case .twoAndFour: .chance
        case .believeQuietBettors, .onePairVersusRaise, .payOffBluffers: .river
        case .betWhenWorseCalls, .wetBigDrySmall, .neverBluffACaller, .oneOpponentToBluff, .bigAgainstCallers:
            .postflop
        }
    }
    /// Best drill to practice a broader coaching habit.
    public static func recommended(for habit: CoachHabit) -> DrillKind {
        switch habit {
        case .startingHands, .position: .preflop
        case .priceToCall: .price
        case .foldingWhenBeaten: .call
        case .bettingForValue: .postflop
        }
    }
    /// Best drill to answer a tendency the pros are attacking.
    static func recommended(forReadHabit habit: String) -> DrillKind {
        let lower = habit.lowercased()
        if lower.contains("reraise") || lower.contains("blind") { return .preflop }
        if lower.contains("river") { return .river }
        if lower.contains("flop") { return .postflop }
        return .call
    }
}

/// Calculation budgets and teaching judgments, separate from poker rules.
enum DrillRules {
    static let sampleCount = 1_500
    /// Enumerate only when the full calculation costs no more than a sampled one.
    static let exactThreshold = sampleCount
    static let maximumRedeals = 12
    static let assumedStack = 1_000
    static let futureBetWarning =
        "Your chance counts both cards to come. If more betting is likely on the next card, the real price is higher."
    static let potRange = 12...120
    static let betFractions = [1.0 / 3.0, 0.5, 2.0 / 3.0, 1.0, 2.0]
    static let answerCount = 4
    static let percentScale = 100.0
    static let nearbyPercentagePoints = 5
    static let bandTolerance = 0.02
    static let boundaryRoundingAllowance = 1e-12
    static let flopDrawMultiplier = 4
    static let turnDrawMultiplier = 2
    static let bandEdges = [0.30, 0.50, 0.70]
    static let seatPositions: [Position] = [.button, .smallBlind, .bigBlind, .underTheGun, .hijack, .cutoff]
    static let priceRule = "A half-pot bet needs 25%. A pot-sized bet needs 33%."
    static func percent(_ value: Double) -> Int { Int((value * percentScale).rounded()) }
}

/// A real shuffled deal. The unseen opponent cards are marginalized over in the calculation.
struct DrillDeal: Equatable, Sendable {
    let hero: [Card]
    let board: [Card]
    let opponent: [Card]
}

/// Four non-overlapping primary bands, with generous grading at their shared edges.
enum ChanceBand: Int, CaseIterable, Sendable {
    case under30, from30To50, from50To70, over70
    var title: String {
        switch self {
        case .under30: "Under 30%"
        case .from30To50: "30% to 50%"
        case .from50To70: "50% to 70%"
        case .over70: "Over 70%"
        }
    }
    static func containing(_ chance: Double) -> Self {
        if chance < DrillRules.bandEdges[0] { return .under30 }
        if chance <= DrillRules.bandEdges[1] { return .from30To50 }
        if chance <= DrillRules.bandEdges[2] { return .from50To70 }
        return .over70
    }
    static func accepted(for chance: Double) -> Set<Self> {
        var result: Set<Self> = [containing(chance)]
        for (index, edge) in DrillRules.bandEdges.enumerated()
        where abs(chance - edge) <= DrillRules.bandTolerance + DrillRules.boundaryRoundingAllowance {
            result.insert(allCases[index])
            result.insert(allCases[index + 1])
        }
        return result
    }
}

/// Immediate arithmetic for a bet into an existing pot.
struct PriceQuestion: Equatable, Sendable {
    let pot: Int
    let bet: Int
    let opponentName: String
    let answers: [Int]
    let correctPercent: Int
    var total: Int { pot + bet + bet }
    var context: String { "The pot is \(pot). \(opponentName) bets \(bet)." }
    var prompt: String { "How often must you win for a call to pay?" }
    var explanation: String {
        "You pay \(bet) to win \(total) in total (the \(pot) pot, the \(bet) bet, and your own \(bet)). \(bet) out of \(total) is \(correctPercent)%."
    }
}

/// Draw completions count distinct cards, excluding overcards and overlapping completions.
struct DrillDraw: Equatable, Sendable {
    let count: Int
    let explanation: String
    init(hero: [Card], board: [Card]) throws {
        let draw = try DrawOuts.count(hero: hero, board: board)
        let straight = draw.openEndedStraight.union(draw.gutshotStraight)
        count = draw.flush.union(straight).count
        guard count > 0 else {
            explanation = ""
            return
        }
        let kind: String
        if draw.flush.isEmpty {
            kind = "straight"
        } else if straight.isEmpty {
            kind = "flush"
        } else {
            kind = "flush or straight"
        }
        let rule =
            board.count == PokerRules.flopBoardCards
            ? "With one card to come, multiply by \(DrillRules.turnDrawMultiplier): about \(count * DrillRules.turnDrawMultiplier)%. Multiply by \(DrillRules.flopDrawMultiplier) (about \(count * DrillRules.flopDrawMultiplier)%) only when you are sure to see both cards, such as when someone is all-in."
            : "With one card to come, multiply by \(DrillRules.turnDrawMultiplier): about \(count * DrillRules.turnDrawMultiplier)%."
        explanation =
            "\(count) cards complete your \(kind). \(rule) This is a rule of thumb for completing your draw, not a promise of winning."
    }
}

/// A computed estimate against a realistic opponent holding assumption.
struct ChanceQuestion: Equatable, Sendable {
    let deal: DrillDeal
    let chance: Double
    let draw: DrillDraw
    let assumption: String
    var prompt: String { "Against these likely hands, how often does this hand win by the end?" }
    var correctBand: ChanceBand { .containing(chance) }
    var acceptedBands: Set<ChanceBand> { ChanceBand.accepted(for: chance) }
    var isClose: Bool { acceptedBands.count > 1 }
    var explanation: String {
        var parts = [
            "Your hand wins \(ChanceWording.estimate(chance)) of the time. \(assumption)",
            HandWording.strength(hero: deal.hero, board: deal.board),
        ]
        if isClose { parts.append("It was close to a band edge; either neighboring answer counts.") }
        if !draw.explanation.isEmpty { parts.append(draw.explanation) }
        return parts.joined(separator: " ")
    }
}

/// The two decisions this lesson compares; no future bets are modeled.
enum DrillDecision: Int, CaseIterable, Sendable {
    case call, fold
    var title: String { self == .call ? "Call" : "Fold" }
    func isAccepted(by verdict: CallVerdict) -> Bool {
        verdict == .close || (self == .call ? verdict == .profitable : verdict == .unprofitable)
    }
}

/// A named opponent's range assumption and the immediate price comparison.
struct CallQuestion: Equatable, Sendable {
    let deal: DrillDeal
    let opponent: OpponentSettings
    let position: Position
    let pot: Int
    let bet: Int
    let chance: Double
    let comparison: PotOddsComparison
    var usedFallback = false
    var context: String { "The pot is \(pot). \(opponent.name) bets \(bet)." }
    var assumption: String {
        usedFallback
            ? "Against the stronger hands \(opponent.name) usually plays."
            : "Against the hands \(opponent.name) would bet this way."
    }
    var futureBetWarning: String? {
        guard deal.board.count == PokerRules.flopBoardCards,
            let draw = try? DrillDraw(hero: deal.hero, board: deal.board), draw.count > 0
        else { return nil }
        return DrillRules.futureBetWarning
    }
    var explanation: String {
        switch comparison.verdict {
        case .profitable: "Your chance beats the price, so a call pays."
        case .unprofitable: "Your chance is below the price, so a fold saves chips."
        case .close: "It is close; either is fine."
        }
    }
    var advice: CallAdvice {
        CallAdvice(equity: chance, price: comparison.requiredEquity, assumption: assumption, verdict: explanation)
    }
}

/// Immutable display and grading data, shared by the UI and deterministic tests.
enum DrillQuestion: Equatable, Sendable {
    case price(PriceQuestion)
    case chance(ChanceQuestion)
    case call(CallQuestion)
    case preflop(PreflopQuestion)
    case shortStack(ShortStackQuestion)
    case postflop(PostflopQuestion)
    case river(RiverQuestion)
    case mistake(MistakeQuestion)
    func accepts(_ answer: Int) -> Bool {
        switch self {
        case .price(let question):
            question.answers.indices.contains(answer) && question.answers[answer] == question.correctPercent
        case .chance(let question): ChanceBand(rawValue: answer).map { question.acceptedBands.contains($0) } ?? false
        case .call(let question): DrillDecision(rawValue: answer)?.isAccepted(by: question.comparison.verdict) ?? false
        case .preflop(let question): question.acceptedIndices.contains(answer)
        case .shortStack(let question): question.acceptedIndices.contains(answer)
        case .postflop(let question): question.acceptedIndices.contains(answer)
        case .river(let question): question.acceptedIndices.contains(answer)
        case .mistake(let question): question.acceptedIndices.contains(answer)
        }
    }
}

/// Serial, off-main-actor generation with an injected random source and bounded computation.
/// The mix counter lasts for this engine's visit; no cards or questions are persisted.
actor DrillEngine<Random: RandomNumberGenerator & Sendable> {
    var random: Random
    private var calls = 0
    private var folds = 0
    let mistakeHands: [HandRecord]
    let endgame: (any EndgameEngine)?
    var mistakeCursor = 0
    init(random: Random, mistakeHands: [HandRecord] = [], endgame: (any EndgameEngine)? = nil) {
        self.random = random
        self.mistakeHands = mistakeHands
        self.endgame = endgame
    }

    func question(_ kind: DrillKind) throws -> DrillQuestion {
        try Task.checkCancellation()
        switch kind {
        case .price: return .price(try priceQuestion())
        case .chance: return .chance(try chanceQuestion())
        case .call: return .call(try callQuestion())
        case .preflop: return .preflop(preflopQuestion())
        case .shortStack: return .shortStack(shortStackQuestion())
        case .postflop: return .postflop(try postflopQuestion())
        case .river: return .river(try riverQuestion())
        case .mistakes: return .mistake(mistakeQuestion())
        }
    }
    func amounts() -> (pot: Int, bet: Int) {
        let pot = Int.random(in: DrillRules.potRange, using: &random)
        let fraction = DrillRules.betFractions.randomElement(using: &random)!
        return (pot, Int((Double(pot) * fraction).rounded()))
    }
    func deal(boardCount: Int? = nil) -> DrillDeal {
        var deck = Deck()
        deck.shuffle(using: &random)
        let hero = deck.deal(PokerRules.holeCards)!
        let opponent = deck.deal(PokerRules.holeCards)!
        let count = boardCount ?? (Bool.random(using: &random) ? PokerRules.flopBoardCards : PokerRules.turnBoardCards)
        return DrillDeal(hero: hero, board: deck.deal(count)!, opponent: opponent)
    }
    func estimate(_ deal: DrillDeal, range: HandRange) throws -> Double {
        // Unknown opponent cards are not dead cards: integrate over the stated range, just as
        // the table does. Tied pots contribute their fractional share to the call comparison.
        try EquityCalculator.calculate(
            hero: deal.hero, board: deal.board, opponents: [.range(range)],
            sampleCount: DrillRules.sampleCount, exactThreshold: DrillRules.exactThreshold, using: &random
        ).equity
    }
    private func priceQuestion() throws -> PriceQuestion {
        let (pot, bet) = amounts()
        let name = TableSettings().opponents.randomElement(using: &random)!.name
        let correct = DrillRules.percent(try PotOdds.price(call: bet, pot: pot + bet))
        let candidates = [
            DrillRules.percent(Double(bet) / Double(pot)),
            DrillRules.percent(Double(bet) / Double(pot + bet)),
            correct + DrillRules.nearbyPercentagePoints, correct - DrillRules.nearbyPercentagePoints,
        ]
        var answers = [correct]
        for candidate in candidates where answers.count < DrillRules.answerCount {
            if (0...Int(DrillRules.percentScale)).contains(candidate), !answers.contains(candidate) {
                answers.append(candidate)
            }
        }
        // Every supported bet size supplies three distinct, plausible distractors above.
        precondition(answers.count == DrillRules.answerCount)
        answers.shuffle(using: &random)
        return PriceQuestion(pot: pot, bet: bet, opponentName: name, answers: answers, correctPercent: correct)
    }
    private func chanceQuestion() throws -> ChanceQuestion {
        let cards = deal()
        let scenarios: [(HandRange, String)] = [
            (StandardRanges.opening(for: .button), "Against the hands a solid button usually raises."),
            (StandardRanges.opening(for: .cutoff), "Against the hands a solid cutoff usually raises."),
            (
                StandardRanges.calling(from: .bigBlind, against: .button),
                "Against the hands a big blind usually calls a late raise with.",
            ),
        ]
        let (assumedRange, assumption) = scenarios.randomElement(using: &random)!
        return ChanceQuestion(
            deal: cards, chance: try estimate(cards, range: assumedRange),
            draw: try DrillDraw(hero: cards.hero, board: cards.board),
            assumption: assumption)
    }
    /// A heads-up public decision before the displayed bet; the dealt opponent cards stay unseen.
    private static func bettingContext(deal: DrillDeal, position: Position, pot: Int) throws -> PolicyContext {
        let seats = (0..<TableRules.minimumSeats).map { seat in
            SeatSnapshot(
                playerID: "\(seat)", displayName: "", stack: DrillRules.assumedStack,
                position: seat == 0 ? position : .button, folded: false, isAllIn: false, streetBet: 0,
                totalContribution: seat == 0 ? pot / TableRules.minimumSeats : pot - pot / TableRules.minimumSeats,
                holeCards: seat == 0 ? deal.opponent : [])
        }
        return try PolicyContext(
            snapshot: .init(
                state: deal.board.count == PokerRules.flopBoardCards ? .flop : .turn,
                seats: seats, button: position == .button ? 0 : 1, board: deal.board, potTotal: pot, actingSeat: 0),
            legalActions: .init(
                canFold: true, canCheck: true, callAmount: nil,
                betRange: TableSettings.bigBlind...DrillRules.assumedStack, raiseRange: nil),
            bigBlind: TableSettings.bigBlind)
    }

    private func callQuestion() throws -> CallQuestion {
        // Seek the less common verdict, breaking ties randomly so the sequence is not alternating.
        let seekCall = calls == folds ? Bool.random(using: &random) : calls < folds
        for attempt in 0...DrillRules.maximumRedeals {
            try Task.checkCancellation()
            let cards = deal()
            let opponent = TableSettings().opponents.randomElement(using: &random)!
            let position = DrillRules.seatPositions[opponent.id]
            let (pot, bet) = amounts()
            let context = try Self.bettingContext(deal: cards, position: position, pot: pot)
            let inferred = try RuleBasedPolicy(personality: opponent.personality, skill: opponent.skill).bettingRange(
                for: position, context: context, action: .bet(bet), excluding: cards.hero, seed: random.next())
            let chance = try EquityCalculator.calculate(
                hero: cards.hero, board: cards.board,
                opponents: [inferred.opponent], sampleCount: DrillRules.sampleCount,
                exactThreshold: DrillRules.exactThreshold, using: &random
            ).equity
            let comparison = try PotOdds.compare(equity: chance, call: bet, pot: pot + bet)
            let isCall = comparison.verdict == .profitable
            if comparison.verdict == .close || isCall == seekCall || attempt == DrillRules.maximumRedeals {
                if comparison.verdict == .profitable { calls += 1 }
                if comparison.verdict == .unprofitable { folds += 1 }
                return CallQuestion(
                    deal: cards, opponent: opponent, position: position, pot: pot, bet: bet,
                    chance: chance, comparison: comparison, usedFallback: inferred.usedFallback)
            }
        }
        // The inclusive final attempt always satisfies the return condition above.
        preconditionFailure("The final bounded attempt always returns")
    }
}
