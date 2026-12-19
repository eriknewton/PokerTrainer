@testable import PokerCore
// Frozen from PlayerPolicy.swift before Job 11 edits. Keep decisions, tuning and draw order unchanged.
import Testing

/// Behavioral character, independent of the accuracy/skill setting.
private enum ReferencePersonality: String, CaseIterable, Sendable {
    case callsALot = "Calls a lot"
    case cautious = "Cautious"
    case aggressive = "Aggressive"
    case wild = "Wild"
    case solid = "Solid"

    /// Short description suitable for the table setup screen.
    var description: String {
        switch self {
        case .callsALot: "Plays too many hands, usually calls, and hates folding."
        case .cautious: "Waits for good cards and gives up readily under pressure."
        case .aggressive: "Chooses hands carefully, then bets and raises often, including bluffs."
        case .wild: "Plays almost anything and makes large, frequent bets."
        case .solid: "Uses standard starting ranges, pot odds, equity estimates, and position."
        }
    }

    /// One-line adjustment the coach can show without poker jargon.
    var counterTip: String {
        switch self {
        case .callsALot: "Bluff less and bet your good hands for more."
        case .cautious: "Take small pots when they hesitate; respect their big bets."
        case .aggressive: "Let them bet into your strong hands and avoid folding every modest hand."
        case .wild: "Wait for a good hand, then let their oversized bets pay you."
        case .solid: "Respect position, choose good starting hands, and compare the call price with your chances."
        }
    }

    /// Shared-engine parameters. These values are authored behavioral judgments, not fitted data.
    var parameters: ReferenceParameters {
        switch self {
        case .callsALot:
            .init(
                playedFraction: 0.80, raiseFrequency: 0.05, betFrequency: 0.18,
                bluffFrequency: 0.01, foldMargin: -0.48, valueThreshold: 0.58, betSize: 0.40,
                usesStandardRanges: false)
        case .cautious:
            .init(
                playedFraction: 0.12, raiseFrequency: 0.55, betFrequency: 0.50,
                bluffFrequency: 0, foldMargin: 0.24, valueThreshold: 0.76, betSize: 0.45,
                usesStandardRanges: false)
        case .aggressive:
            .init(
                playedFraction: 0.28, raiseFrequency: 0.85, betFrequency: 0.90,
                bluffFrequency: 0.24, foldMargin: -0.02, valueThreshold: 0.48, betSize: 0.75,
                usesStandardRanges: false)
        case .wild:
            .init(
                playedFraction: 0.88, raiseFrequency: 0.90, betFrequency: 0.95,
                bluffFrequency: 0.40, foldMargin: -0.25, valueThreshold: 0.35, betSize: 1.15,
                usesStandardRanges: false)
        case .solid:
            .init(
                playedFraction: 0.25, raiseFrequency: 0.95, betFrequency: 0.90,
                bluffFrequency: 0.025, foldMargin: 0.035, valueThreshold: 0.53, betSize: 0.65,
                usesStandardRanges: true)
        }
    }
}

/// Named tuning values consumed by the single rule-based decision engine.
private struct ReferenceParameters: Equatable, Sendable {
    /// Approximate fraction of ranked starting hands considered playable outside standard charts.
    let playedFraction: Double
    /// Chance to raise rather than call with a playable starting hand.
    let raiseFrequency: Double
    /// Chance to bet or raise a value hand.
    let betFrequency: Double
    /// Chance to bluff when no value bet is available, reduced in multiway pots.
    let bluffFrequency: Double
    /// Added equity required above pot odds; negative values deliberately overcall.
    let foldMargin: Double
    /// Estimated pot share required to make a value bet.
    let valueThreshold: Double
    /// Preferred fraction of the pot to bet after the flop.
    let betSize: Double
    /// Whether to use the standard position and defense charts before the flop.
    let usesStandardRanges: Bool
}

/// Decision accuracy and sizing discipline; does not replace a player's personality.
private enum ReferenceSkill: String, CaseIterable, Sendable {
    case beginner, regular, strong
    // Judgment calls: stronger levels make fewer/smaller errors and use more equity samples.
    var mistakeRate: Double {
        switch self {
        case .beginner: 0.28
        case .regular: 0.10
        case .strong: 0.015
        }
    }
    var sizingNoise: Double {
        switch self {
        case .beginner: 0.60
        case .regular: 0.25
        case .strong: 0.06
        }
    }
    var samples: Int {
        switch self {
        case .beginner: 16
        case .regular: 32
        case .strong: 64
        }
    }
}

/// One fast decision engine with five personalities and three accuracy levels.
/// Strong Solid is an equity-based heuristic, without hidden-card access or optimal-play claims.
private struct ReferencePolicy: PlayerPolicy, Sendable {
    /// The player's persistent behavioral character.
    let personality: ReferencePersonality
    /// Accuracy and bet-sizing discipline.
    let skill: ReferenceSkill

    /// Nominal starting holdings used by this personality, before mistakes or betting pressure.
    /// Solid uses position charts; the big blind uses its defense range versus the button.
    /// Other personalities use the same ranked-hand cutoff as their preflop decisions.
    /// This is a stated coaching assumption, not an inference from an opponent's actual cards.
    func playingRange(for position: Position) -> HandRange {
        if personality.parameters.usesStandardRanges {
            return position == .bigBlind
                ? StandardRanges.calling(from: position, against: .button) : StandardRanges.opening(for: position)
        }
        var range = HandRange()
        for hand in HandClass.allCases
        where Self.startingPercentiles[hand, default: 1] < personality.parameters.playedFraction {
            try! range.setWeight(1, for: hand)
        }
        return range
    }

    // Both actual preflop play and inference read these same charts and opener selection.
    func preflopCharts(in context: PolicyContext) -> (opening: HandRange, calling: HandRange, raising: HandRange) {
        let highest = context.seats.map(\.streetBet).max() ?? context.bigBlind
        let opener = context.seats.indices.first { $0 != context.seat && context.seats[$0].streetBet == highest }
        let position = opener.map { context.seats[$0].position } ?? .underTheGun
        return (
            StandardRanges.opening(for: context.seats[context.seat].position),
            StandardRanges.calling(from: context.seats[context.seat].position, against: position),
            StandardRanges.reraising(against: position)
        )
    }

    // Nominal candidates before action conditioning. A defender can hold calling or reraising
    // hands absent from its opening chart; inclusion frequency is applied once by policy queries.
    func preflopPlayingRange(in context: PolicyContext) -> HandRange {
        let position = context.seats[context.seat].position
        guard personality.parameters.usesStandardRanges,
            (context.seats.map(\.streetBet).max() ?? context.bigBlind) > context.bigBlind
        else {
            return playingRange(for: position)
        }
        let charts = preflopCharts(in: context)
        var range = HandRange()
        for hand in HandClass.allCases where charts.calling[hand] > 0 || charts.raising[hand] > 0 {
            try! range.setWeight(1, for: hand)
        }
        return range
    }

    /// Returns the range assumptions used after the flop, one per live opponent.
    /// A current bettor is assigned the standard cutoff opening range; others the broad
    /// limped-pot range. This deliberately simple estimate uses information only;
    /// it does not infer a specific personality or pretend to know action history.
    func opponentAssumptions(in context: PolicyContext) -> [EquityOpponent] {
        context.seats.indices.filter { $0 != context.seat && !context.seats[$0].folded }.map { index in
            let isBettor = context.seats[index].streetBet > context.seats[context.seat].streetBet
            return .range(isBettor ? StandardRanges.opening(for: .cutoff) : StandardRanges.limped)
        }
    }

    /// Chooses from the engine's legal actions; equity failures fall back to check/fold.
    /// Work is bounded by skill's fixed sample budget, never exact enumeration on this path.
    func action<R: RandomNumberGenerator>(in context: PolicyContext, using generator: inout R) -> PlayerAction {
        action(in: context, estimate: nil, using: &generator)
    }

    // The inference path reuses distributions, not decision outcomes. All decisions
    // still pass through these same rules; ordinary opponent play uses the original calculator.
    func action<R: RandomNumberGenerator>(
        in context: PolicyContext, estimate: PolicyEquitySampler?,
        using generator: inout R
    ) -> PlayerAction {
        let parameters = personality.parameters
        let legal = context.legalActions
        let passive = fallback(legal)
        let mistake = Double.random(in: 0..<1, using: &generator) < skill.mistakeRate
        let error = mistake ? Double.random(in: -Tuning.equityError...Tuning.equityError, using: &generator) : 0
        if context.state == .preflop {
            return preflop(context, parameters: parameters, error: error, using: &generator)
        }
        let opponents = opponentAssumptions(in: context)
        let estimated: Double?
        if let estimate {
            estimated = try? estimate.calculate(hero: context.holeCards, samples: skill.samples, using: &generator)
        } else {
            estimated = try? EquityCalculator.calculate(
                hero: context.holeCards, board: context.board,
                opponents: opponents, sampleCount: skill.samples, exactThreshold: 0, using: &generator
            ).equity
        }
        guard let estimated else { return passive }
        let equity = min(1, max(0, estimated + error))
        let call = legal.callAmount ?? 0
        // Cap all streets' contributions at what this seat can win after calling. The shared
        // equity remains a conservative full-field estimate, rather than separate side-pot equities.
        let price = (try? PotOdds.price(call: call, pot: context.potAvailableToCall)) ?? 1
        let inPosition = context.seats.indices.filter { $0 != context.seat && !context.seats[$0].folded }.allSatisfy {
            distanceFromButton($0, context) < distanceFromButton(context.seat, context)
        }
        let positionDiscount = inPosition ? Tuning.positionDiscount : 0
        if call > 0 && equity < price + parameters.foldMargin - positionDiscount { return passive }
        let value = equity >= parameters.valueThreshold
        let bluffChance = parameters.bluffFrequency / Double(max(1, opponents.count * opponents.count))
        let shouldBet = Double.random(in: 0..<1, using: &generator) < (value ? parameters.betFrequency : bluffChance)
        if shouldBet, let aggressive = sizedAction(context, fraction: parameters.betSize, using: &generator) {
            return aggressive
        }
        return legal.canCheck ? .check : legal.callAmount != nil ? .call : passive
    }

    private func preflop<R: RandomNumberGenerator>(
        _ context: PolicyContext, parameters: ReferenceParameters,
        error: Double, using generator: inout R
    ) -> PlayerAction {
        let legal = context.legalActions
        guard let hand = try? HandClass(cards: context.holeCards) else { return fallback(legal) }
        let own = context.seats[context.seat]
        let highest = context.seats.map(\.streetBet).max() ?? context.bigBlind
        let raised = highest > context.bigBlind
        var play: Bool
        var raise: Bool
        if parameters.usesStandardRanges {
            let charts = preflopCharts(in: context)
            let opening = charts.opening
            let reraising = charts.raising
            let calling = charts.calling
            let ticket = Double.random(in: 0..<1, using: &generator)
            raise = ticket < (raised ? reraising[hand] : opening[hand])
            play = raise || (raised && ticket < calling[hand]) || legal.canCheck
            if raised && Double(highest) > Double(context.bigBlind) * Tuning.largePreflopRaise {
                // Against repeated or oversized raises, continue only the premium value core.
                play = hand.high >= .queen && hand.kind == .pair || hand.high == .ace && hand.low == .king
                raise = play && hand.kind == .pair && hand.high >= .king
            }
            if error > Tuning.preflopMistakeThreshold { play = true }
            if error < -Tuning.preflopMistakeThreshold {
                play = false
                raise = false
            }
        } else {
            let percentile = Self.startingPercentiles[hand, default: 1]
            let pressure =
                raised
                ? min(Tuning.maximumPressure, Double(highest) / Double(context.bigBlind) * Tuning.pressurePerBlind) : 0
            let tightening = max(0, parameters.foldMargin) * pressure
            play = percentile < parameters.playedFraction + error - tightening
            raise = play && Double.random(in: 0..<1, using: &generator) < parameters.raiseFrequency
            // Do not enter an endless minimum-reraise war with every playable hand.
            if raised && own.streetBet > context.bigBlind && percentile > Tuning.premiumFraction { raise = false }
        }
        guard play else { return fallback(legal) }
        if raise, let range = legal.raiseRange {
            let limpers = context.seats.indices.filter {
                $0 != context.seat && context.seats[$0].streetBet == context.bigBlind
                    && context.seats[$0].position != .bigBlind
            }.count
            let desired =
                raised
                ? Double(highest) * Tuning.reraiseMultiple
                : Double(context.bigBlind) * (Tuning.openingMultiple + Double(limpers))
            return .raise(to: clamped(desired * sizingFactor(using: &generator), to: range))
        }
        return legal.canCheck ? .check : legal.callAmount != nil ? .call : fallback(legal)
    }

    private func sizedAction<R: RandomNumberGenerator>(
        _ context: PolicyContext, fraction: Double,
        using generator: inout R
    ) -> PlayerAction? {
        let legal = context.legalActions
        let call = legal.callAmount ?? 0
        let wager = (Double(context.pot) + Double(call)) * fraction * sizingFactor(using: &generator)
        if let range = legal.betRange { return .bet(clamped(wager, to: range)) }
        if let range = legal.raiseRange {
            let total = Double(context.seats[context.seat].streetBet) + Double(call) + wager
            return .raise(to: clamped(total, to: range))
        }
        return nil
    }

    private func sizingFactor<R: RandomNumberGenerator>(using generator: inout R) -> Double {
        1 + Double.random(in: -skill.sizingNoise...skill.sizingNoise, using: &generator)
    }

    private func clamped(_ desired: Double, to range: ClosedRange<Int>) -> Int {
        // Compare before converting: Double(Int.max) rounds up and cannot be converted back.
        if desired >= Double(range.upperBound) { return range.upperBound }
        if desired <= Double(range.lowerBound) { return range.lowerBound }
        return Int(desired.rounded(.down))
    }

    private func fallback(_ legal: LegalActions) -> PlayerAction {
        if legal.canCheck { return .check }
        if legal.canFold { return .fold }
        if legal.callAmount != nil { return .call }
        if let range = legal.betRange { return .bet(range.lowerBound) }
        return .raise(to: legal.raiseRange!.lowerBound)
    }

    private func distanceFromButton(_ seat: Int, _ context: PolicyContext) -> Int {
        (seat - context.button - 1 + context.seats.count) % context.seats.count
    }

    // Deterministic heuristic ordering for the four non-chart personalities. Pair strength,
    // high cards, suitedness and connectivity all contribute; coefficients are judgments.
    func startingPercentile(cards: [Card]) -> Double {
        (try? HandClass(cards: cards)).map { Self.startingPercentiles[$0, default: 1] } ?? 1
    }

    private static let startingPercentiles: [HandClass: Double] = {
        func score(_ hand: HandClass) -> Double {
            let high = Double(hand.high.rawValue)
            let low = Double(hand.low.rawValue)
            if hand.kind == .pair { return Tuning.pairBonus + high * Tuning.pairMultiplier }
            let gap = high - low - 1
            return high + low * Tuning.lowCardWeight + (hand.kind == .suited ? Tuning.suitedBonus : 0)
                - min(gap, Tuning.maximumGapPenalty) * Tuning.gapPenalty
        }
        let ordered = HandClass.allCases.sorted {
            let a = score($0)
            let b = score($1)
            return a == b ? $0.description < $1.description : a > b
        }
        var count = 0
        var result: [HandClass: Double] = [:]
        for hand in ordered {
            result[hand] = Double(count) / Double(HandRange.totalCombinations)
            count += hand.combinationCount
        }
        return result
    }()

    private enum Tuning {
        // All tuning below is a replaceable behavioral judgment, not a poker law.
        static let equityError = 0.22
        static let positionDiscount = 0.015
        static let largePreflopRaise = 8.0
        static let preflopMistakeThreshold = 0.10
        static let maximumPressure = 3.0
        static let pressurePerBlind = 0.08
        static let premiumFraction = 0.025
        static let reraiseMultiple = 3.0
        static let openingMultiple = 2.5
        static let pairBonus = 12.0
        static let pairMultiplier = 1.5
        static let lowCardWeight = 0.55
        static let suitedBonus = 2.0
        static let maximumGapPenalty = 4.0
        static let gapPenalty = 0.55
    }
}

private enum CompatibilityCases {
    static let contextsPerPolicy = 320  // Forty cases for each of eight street/pressure combinations.
    static let stack = 1_000
    static let bigBlind = 10
    static let seed: UInt64 = 0x11C0DE
    static func context(index: Int) throws -> PolicyContext {
        var random = SeededGenerator(seed: seed + UInt64(index))
        var deck = Deck()
        deck.shuffle(using: &random)
        let states: [HandState] = [.preflop, .flop, .turn, .river]
        let state = states[(index / 2) % states.count]
        let boardCount =
            state == .preflop
            ? 0
            : state == .flop
                ? PokerRules.flopBoardCards : state == .turn ? PokerRules.turnBoardCards : PokerRules.riverBoardCards
        let cards = deck.deal(PokerRules.holeCards)!
        let board = deck.deal(boardCount)!
        let facing = !index.isMultiple(of: 2)
        let bet = facing ? Int.random(in: bigBlind...(bigBlind * 12), using: &random) : state == .preflop ? bigBlind : 0
        let call: Int? = bet > 0 ? bet : nil
        let positions: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind, .bigBlind]
        let liveSeats = 2 + index % (TableRules.trainerSeats - 1)
        let seats = positions.indices.map { seat in
            SeatSnapshot(
                playerID: "\(seat)", displayName: "Seat \(seat)", stack: stack,
                position: positions[(seat + index) % positions.count], folded: seat >= liveSeats,
                isAllIn: false, streetBet: seat == 1 ? bet : 0,
                totalContribution: bigBlind + (seat == 1 ? bet : 0), holeCards: seat == 0 ? cards : [])
        }
        let canRaise = state == .preflop || facing
        return try PolicyContext(
            snapshot: .init(
                state: state, seats: seats, button: index % seats.count,
                board: board, potTotal: seats.reduce(0) { $0 + $1.totalContribution }, actingSeat: 0),
            legalActions: .init(
                canFold: true, canCheck: call == nil, callAmount: call,
                betRange: canRaise ? nil : bigBlind...stack, raiseRange: canRaise ? (bet * 2)...stack : nil),
            bigBlind: bigBlind)
    }
}

@Test func unchangedPersonalitiesMatchFrozenPolicyActionsAndRandomDraws() throws {
    for personality in [PlayerPersonality.aggressive, .wild, .solid] {
        for skill in PlayerSkill.allCases {
            let policy = RuleBasedPolicy(personality: personality, skill: skill)
            let reference = ReferencePolicy(
                personality: ReferencePersonality(rawValue: personality.rawValue)!,
                skill: ReferenceSkill(rawValue: skill.rawValue)!)
            for index in 0..<CompatibilityCases.contextsPerPolicy {
                let context = try CompatibilityCases.context(index: index)
                var actual = SeededGenerator(seed: UInt64(index))
                var frozen = SeededGenerator(seed: UInt64(index))
                #expect(
                    policy.action(in: context, using: &actual) == reference.action(in: context, using: &frozen),
                    "\(personality) \(skill), context \(index)")
                #expect(actual.next() == frozen.next(), "Random draw consumption changed")
            }
        }
    }
    print("UNCHANGED: 2,880 decisions and generator states match frozen policy")
}

@Test func quietPlayersCheckedToMatchFrozenPolicy() throws {
    // Their betting behavior when checked to must also remain exactly as before.
    for personality in [PlayerPersonality.callsALot, .cautious] {
        for skill in PlayerSkill.allCases {
            let policy = RuleBasedPolicy(personality: personality, skill: skill)
            let reference = ReferencePolicy(
                personality: ReferencePersonality(rawValue: personality.rawValue)!,
                skill: ReferenceSkill(rawValue: skill.rawValue)!)
            for index in 0..<CompatibilityCases.contextsPerPolicy where index.isMultiple(of: 2) {
                let context = try CompatibilityCases.context(index: index)
                guard context.state != .preflop else { continue }
                var actual = SeededGenerator(seed: UInt64(index))
                var frozen = SeededGenerator(seed: UInt64(index))
                #expect(policy.action(in: context, using: &actual) == reference.action(in: context, using: &frozen))
                #expect(actual.next() == frozen.next())
            }
        }
    }
}
