extension RuleBasedPolicy {
    func preflop<Generator: RandomNumberGenerator>(
        _ context: PolicyContext, parameters: PersonalityParameters,
        error: Double, using generator: inout Generator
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
            raise =
                play && Double.random(in: 0..<1, using: &generator) < parameters.raiseFrequency
                && percentile < parameters.preflopRaiseShare
            // Do not enter an endless minimum-reraise war with every playable hand.
            if raised && own.streetBet > context.bigBlind && percentile > Tuning.premiumFraction { raise = false }
        }
        guard play else { return fallback(legal) }
        if raise, let range = legal.raiseRange {
            return preflopRaise(context, raised: raised, highest: highest, range: range, using: &generator)
        }
        if legal.canCheck { return .check }
        if legal.callAmount != nil { return .call }
        return fallback(legal)
    }

    /// A sizing draw happens only after the hand has chosen to raise and a legal range exists.
    private func preflopRaise<Generator: RandomNumberGenerator>(
        _ context: PolicyContext, raised: Bool, highest: Int, range: ClosedRange<Int>, using generator: inout Generator
    ) -> PlayerAction {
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

    // Deterministic heuristic ordering for the four non-chart personalities. Pair strength,
    // high cards, suitedness and connectivity all contribute; coefficients are judgments.
    func startingPercentile(cards: [Card]) -> Double {
        (try? HandClass(cards: cards)).map { Self.startingPercentiles[$0, default: 1] } ?? 1
    }

    static let startingPercentiles: [HandClass: Double] = {
        func score(_ hand: HandClass) -> Double {
            let high = Double(hand.high.rawValue)
            let low = Double(hand.low.rawValue)
            if hand.kind == .pair { return Tuning.pairBonus + high * Tuning.pairMultiplier }
            let gap = high - low - 1
            return high + low * Tuning.lowCardWeight + (hand.kind == .suited ? Tuning.suitedBonus : 0)
                - min(gap, Tuning.maximumGapPenalty) * Tuning.gapPenalty
        }
        let ordered = HandClass.allCases.sorted {
            let leftScore = score($0)
            let rightScore = score($1)
            return leftScore == rightScore ? $0.description < $1.description : leftScore > rightScore
        }
        var count = 0
        var result: [HandClass: Double] = [:]
        for hand in ordered {
            result[hand] = Double(count) / Double(HandRange.totalCombinations)
            count += hand.combinationCount
        }
        return result
    }()
}
