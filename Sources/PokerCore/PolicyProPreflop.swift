/// The pros before the flop: sound charts for their strong hands, plus steals, light reraises,
/// squeezes and 4-bets sized to the read on you. Every move is tagged so the coach can name it.
extension RuleBasedPolicy {
    var proStyle: ProStyle { ProStyle.of(personality) }

    func proDecision<Generator: RandomNumberGenerator>(
        in context: PolicyContext, estimate: PolicyEquitySampler?, using generator: inout Generator
    ) -> PolicyDecision {
        if context.state == .preflop, let decision = proPreflop(context, using: &generator) { return decision }
        if context.state != .preflop, let decision = proPostflop(context, estimate: estimate, using: &generator) {
            return decision
        }
        return PolicyDecision(action: ruleAction(in: context, estimate: estimate, using: &generator))
    }

    /// How much more (above 1) or less (below 1) often to make a move against you, from how often you
    /// fold to it compared with a typical player. 1 when you are not in the hand.
    ///
    /// Your rate is pulled toward the typical one by `PopulationHabits.priorWeight` imaginary chances,
    /// so a few hands never trigger a wild swing, and the move's strength grows with the sample. The
    /// result stays inside the research note's bluff caps: at most 1.5 times as often (2 once the read
    /// is fully trusted) and never below a third, so neither always calling nor always folding wins.
    func readFactor(
        _ rate: KeyPath<PlayerRead, PlayerRead.Rate>, population: Double, trust: Int, context: PolicyContext
    ) -> Double {
        guard let read, target != context.seat, context.seats.indices.contains(target),
            !context.seats[target].folded
        else { return 1 }
        let observed = read[keyPath: rate]
        let prior = PopulationHabits.priorWeight
        let estimate = (Double(observed.hits) + population * prior) / (Double(observed.chances) + prior)
        let strength = min(1, Double(observed.chances) / Double(trust))
        let factor = 1 + proStyle.adapt * strength * (estimate / population - 1)
        let ceiling = strength >= 1 ? ProTuning.trustedCeiling : ProTuning.ceiling
        return min(ceiling, max(ProTuning.floor, factor))
    }

    private func proPreflop<Generator: RandomNumberGenerator>(
        _ context: PolicyContext, using generator: inout Generator
    ) -> PolicyDecision? {
        guard let hand = try? HandClass(cards: context.holeCards) else { return nil }
        let style = proStyle
        let position = context.seats[context.seat].position
        let percentile = Self.startingPercentiles[hand, default: 1]
        let raisers = context.preflopRaisers
        let ticket = Double.random(in: 0..<1, using: &generator)
        let charts = preflopCharts(in: context)
        let big = Double(context.bigBlind)
        let legal = context.legalActions
        let targetInHand =
            target != context.seat && context.seats.indices.contains(target) && !context.seats[target].folded
        let targetVpip =
            targetInHand ? read?.playsHand.share(minimum: PopulationHabits.minimumPreflopChances) : nil
        let targetPfr =
            targetInHand ? read?.raisesFirst.share(minimum: PopulationHabits.minimumPreflopChances) : nil
        let targetLoosePassive =
            if let vpip = targetVpip, let pfr = targetPfr {
                vpip > ProTuning.looseVpip && (vpip - pfr) > ProTuning.passiveVpipGap
            } else { false }
        let targetTight = targetVpip.map { $0 < ProTuning.tightVpip } ?? false

        func sizedRaise(_ desired: Double, tactic: PressureTactic?) -> PolicyDecision {
            guard let range = legal.raiseRange else {
                return .init(action: legal.callAmount != nil ? .call : fallback(legal), tactic: tactic)
            }
            let jittered = desired * sizingFactor(using: &generator)
            return .init(action: .raise(to: clamped(jittered, to: range)), tactic: tactic)
        }

        switch raisers.count {
        case 0:
            let limpers = context.actions(on: .preflop).filter { $0.action == .call }.map(\.seat)
            if limpers.isEmpty {
                let late = [.cutoff, .button, .smallBlind].contains(position)
                let blindsFold = readFactor(
                    \.foldsBlindToSteal, population: PopulationHabits.foldsBlindToSteal,
                    trust: PopulationHabits.trustPreflop, context: context)
                let targetInBlind =
                    targetInHand && [.smallBlind, .bigBlind].contains(context.seats[target].position)
                let tightBonus = targetInBlind && targetTight ? ProTuning.tightStealBonus : 0
                // Early seats open the standard chart; only the late seats widen it to steal.
                let width =
                    late
                    ? ProTuning.chartShare(position) + style.stealExtra * (targetInBlind ? blindsFold : 1) + tightBonus
                    : 0
                if charts.opening[hand] > ticket || percentile < width {
                    let size = big * (position == .smallBlind ? ProTuning.blindOpen : ProTuning.open)
                    let stealing = late && targetInBlind
                    return sizedRaise(size, tactic: stealing ? .steal : nil)
                }
                return .init(action: legal.canCheck ? .check : .fold)
            }
            // Someone called the blind: raise them with a wider range, wider still against a loose caller.
            let looseBonus = limpers.contains(target) && targetLoosePassive ? ProTuning.looseIsolateBonus : 0
            let width = ProTuning.isolateShare + style.stealExtra + looseBonus
            if charts.opening[hand] > ticket || percentile < width {
                let size = big * (ProTuning.isolate + Double(limpers.count))
                return sizedRaise(size, tactic: limpers.contains(target) ? .isolate : nil)
            }
            if legal.canCheck { return .init(action: .check) }
            // In late position or SB, selectively over-limp playable suited/pair hands behind limpers.
            if legal.callAmount != nil, [.button, .smallBlind].contains(position),
                StandardRanges.limped[hand] > ticket
            {
                return .init(action: .call)
            }
            return .init(action: .fold)
        case 1:
            let opener = raisers[0]
            let raiseIndex = context.line.lastIndex { $0.isAggressive }!
            let callers = context.line[(raiseIndex + 1)...].filter { $0.action == .call }.count
            let openSize = Double(context.seats.map(\.streetBet).max() ?? context.bigBlind)
            let openBlinds = openSize / big
            let folds = readFactor(
                \.foldsToReraise, population: PopulationHabits.foldsToReraise,
                trust: PopulationHabits.trustPreflop, context: context)
            let value =
                charts.raising[hand] > ticket
                || (opener == target && targetLoosePassive && Self.valueReraiseVersusLoose.contains(hand))
            let looseBluffScale = (opener == target && targetLoosePassive) ? 0.5 : 1.0
            let lightRate =
                style.lightReraise * (opener == target ? folds : 1) * (callers > 0 ? ProTuning.squeezeShare : 1)
                * looseBluffScale
            let light =
                Self.lightReraiseHands.contains(hand) && Double.random(in: 0..<1, using: &generator) < lightRate
            let inPosition = context.distanceFromButton(context.seat) > context.distanceFromButton(opener)
            if value || light, openBlinds <= ProTuning.maxOpenToLightReraise || value {
                let multiple =
                    (inPosition ? ProTuning.reraiseInPosition : ProTuning.reraiseOutOfPosition)
                    + Double(callers) * ProTuning.perCaller
                let tactic: PressureTactic? =
                    callers > 0
                    ? .squeeze
                    : opener == target || context.line.contains { $0.seat == target } ? .lightReraise : nil
                return sizedRaise(openSize * multiple, tactic: tactic)
            }
            // Calling range against a single open: respect oversized opens and tight openers.
            if legal.callAmount != nil {
                if openBlinds > ProTuning.oversizedOpenBlinds {
                    if Self.fourBetValue.contains(hand)
                        || (openBlinds <= ProTuning.hugeOpenBlinds && Self.threeBetCallsOutOfPosition.contains(hand))
                    {
                        return .init(action: .call)
                    }
                    return .init(action: .fold)
                }
                let tightPenalty = (opener == target && targetTight) ? 0.25 : 0
                if charts.calling[hand] > ticket + tightPenalty {
                    return .init(action: .call)
                }
            }
            return .init(action: legal.canCheck ? .check : .fold)
        case 2:
            // Facing a 3-bet (either after our open or cold-facing a 3-bet):
            // 4-bet value and bluffs, call with position- and stack-depth-aware hands, fold the rest.
            let reraiser = raisers[1]
            let wasOpener = raisers[0] == context.seat
            let wideReraiser =
                reraiser == target
                && (read?.reraises.share(minimum: PopulationHabits.minimumPreflopChances) ?? 0)
                    > PopulationHabits.reraises * ProTuning.wideReraiserMultiple
            let highest = Double(context.seats.map(\.streetBet).max() ?? context.bigBlind)
            let betBlinds = highest / big
            let effectiveStackBB = effectiveBigBlinds(against: reraiser, in: context)
            if Self.fourBetValue.contains(hand)
                || (wasOpener && wideReraiser && Self.fourBetVersusWide.contains(hand))
            {
                let canJamWide =
                    wasOpener && wideReraiser && !Self.fourBetValue.contains(hand)
                    && effectiveStackBB <= ProTuning.maxJamStackBigBlinds
                if canJamWide, let range = legal.raiseRange {
                    return .init(
                        action: .raise(to: range.upperBound), tactic: reraiser == target ? .fourBet : nil)
                }
                if Self.fourBetValue.contains(hand)
                    || (wideReraiser && Self.fourBetDeepVersusWide.contains(hand))
                {
                    return sizedRaise(highest * ProTuning.fourBet, tactic: reraiser == target ? .fourBet : nil)
                }
            }
            let folds = readFactor(
                \.foldsToReraise, population: PopulationHabits.foldsToReraise,
                trust: PopulationHabits.trustPreflop, context: context)
            if wasOpener, Self.fourBetBluffs.contains(hand), betBlinds <= ProTuning.maxThreeBetToBluffBlinds,
                ticket < proStyle.fourBetBluff * folds
            {
                return sizedRaise(highest * ProTuning.fourBet, tactic: reraiser == target ? .fourBet : nil)
            }
            // Genuine 3-bet calling range (never falls through to PolicyPreflop's >8BB fold-all trap).
            if legal.callAmount != nil {
                let inPosition = context.distanceFromButton(context.seat) > context.distanceFromButton(reraiser)
                let hugeThreeBet = betBlinds > ProTuning.largeThreeBetBlinds
                let shortEffective = effectiveStackBB < ProTuning.shortEffectiveBigBlinds
                if Self.fourBetValue.contains(hand) { return .init(action: .call) }
                if wasOpener && !hugeThreeBet {
                    if inPosition && !shortEffective && Self.threeBetCallsInPosition.contains(hand) {
                        return .init(action: .call)
                    }
                    if Self.threeBetCallsOutOfPosition.contains(hand) {
                        return .init(action: .call)
                    }
                } else if !wasOpener && !hugeThreeBet && inPosition && Self.coldThreeBetCalls.contains(hand) {
                    return .init(action: .call)
                }
            }
            return .init(action: legal.canCheck ? .check : .fold)
        case 3:
            // Facing a 4-bet: jam/call premium value, continue medium-strong hands IP or vs wide 4-bettors,
            // and mix small suited ace bluff jams so 4-bets are never free.
            let fourBettor = raisers[2]
            let wasReraiser = raisers[1] == context.seat
            let wideFourBettor =
                fourBettor == target
                && (read?.reraises.share(minimum: PopulationHabits.minimumPreflopChances) ?? 0)
                    >= PopulationHabits.reraises
            let effectiveStackBB = effectiveBigBlinds(against: fourBettor, in: context)
            let inPosition = context.distanceFromButton(context.seat) > context.distanceFromButton(fourBettor)
            if Self.fourBetValue.contains(hand)
                || (wasReraiser && wideFourBettor
                    && (Self.versusFourBet.contains(hand)
                        || (Self.fourBetBluffs.contains(hand) && ticket < ProTuning.fourBetBluffJam)))
            {
                if let range = legal.raiseRange {
                    return .init(
                        action: .raise(to: range.upperBound),
                        tactic: fourBettor == target ? .stackPressure : nil)
                }
                return .init(action: legal.callAmount != nil ? .call : fallback(legal))
            }
            if wasReraiser, legal.callAmount != nil, inPosition, effectiveStackBB >= ProTuning.deepStackBigBlinds,
                Self.fourBetCallsInPosition.contains(hand)
            {
                return .init(action: .call)
            }
            return .init(action: legal.canCheck ? .check : .fold)
        default:
            // Facing a 5-bet+: continue with top value core (KK+, AKs, plus QQ at shallow stacks or vs wide).
            let effectiveStackBB =
                raisers.last.map { effectiveBigBlinds(against: $0, in: context) } ?? 100
            let continueHand =
                Self.fiveBetCore.contains(hand)
                || (hand == HandClass("QQ") && effectiveStackBB <= ProTuning.maxJamStackBigBlinds)
            if continueHand {
                if let range = legal.raiseRange { return .init(action: .raise(to: range.upperBound)) }
                if legal.callAmount != nil { return .init(action: .call) }
            }
            return .init(action: legal.canCheck ? .check : .fold)
        }
    }

    private func effectiveBigBlinds(against opponent: Int, in context: PolicyContext) -> Double {
        let own = context.seats[context.seat]
        let ownTotal = own.stack + own.streetBet
        guard context.seats.indices.contains(opponent) else { return Double(ownTotal) / Double(context.bigBlind) }
        let opp = context.seats[opponent]
        let oppTotal = opp.stack + opp.streetBet
        return Double(min(ownTotal, oppTotal)) / Double(max(1, context.bigBlind))
    }

    static let fiveBetCore: Set<HandClass> = Set(["AA", "KK", "AKs"].compactMap(HandClass.init))
    static let versusFourBet: Set<HandClass> = Set(["JJ", "TT", "AQs", "AJs", "KQs"].compactMap(HandClass.init))
    static let fourBetCallsInPosition: Set<HandClass> = Set(["JJ", "TT", "AQs", "KQs"].compactMap(HandClass.init))
    static let valueReraiseVersusLoose: Set<HandClass> = Set(
        ["JJ", "TT", "AQs", "AQo", "AJs", "KQs"].compactMap(HandClass.init))
    static let threeBetCallsInPosition: Set<HandClass> = Set(
        [
            "JJ", "TT", "99", "88", "77", "66",
            "AQs", "AJs", "ATs", "AQo",
            "KQs", "KJs", "KTs",
            "QJs", "QTs", "JTs", "T9s", "98s", "87s", "76s",
        ].compactMap(HandClass.init))
    static let threeBetCallsOutOfPosition: Set<HandClass> = Set(
        ["JJ", "TT", "99", "88", "AQs", "AJs", "AQo", "KQs", "KJs", "QJs", "JTs", "T9s"].compactMap(HandClass.init))
    static let coldThreeBetCalls: Set<HandClass> = Set(["JJ", "TT", "AQs", "KQs"].compactMap(HandClass.init))
    static let lightReraiseHands: Set<HandClass> = Set(
        [
            "A5s", "A4s", "A3s", "A2s", "K9s", "KTs", "Q9s", "QTs", "J9s", "T9s", "98s", "87s", "76s", "65s",
            "54s", "AJo", "KQo", "KJo", "ATo", "QJo",
        ].compactMap(HandClass.init))
    static let fourBetValue: Set<HandClass> = Set(["AA", "KK", "QQ", "AKs", "AKo"].compactMap(HandClass.init))
    /// Against someone who reraises far too often, these jam at shallow-to-medium depth.
    static let fourBetVersusWide: Set<HandClass> = Set(
        ["JJ", "TT", "99", "88", "AQs", "AQo", "AJs", "KQs", "A5s", "A4s"].compactMap(HandClass.init))
    static let fourBetDeepVersusWide: Set<HandClass> = Set(["JJ", "AQs", "AJs"].compactMap(HandClass.init))
    static let fourBetBluffs: Set<HandClass> = Set(["A5s", "A4s", "A3s", "A2s", "K5s"].compactMap(HandClass.init))
}

/// Sizes and widths the pros use; judgments from the research note, in big blinds or pot fractions.
enum ProTuning {
    static let open = 2.5
    static let blindOpen = 3.0
    static let isolate = 3.5
    static let isolateShare = 0.22
    static let looseIsolateBonus = 0.08
    static let tightStealBonus = 0.06
    static let looseVpip = 0.35
    static let passiveVpipGap = 0.12
    static let tightVpip = 0.18
    static let reraiseInPosition = 3.0
    static let reraiseOutOfPosition = 4.0
    static let perCaller = 1.0
    /// Squeezes are made less often than heads-up light reraises: the caller can wake up.
    static let squeezeShare = 0.7
    static let fourBet = 2.3
    /// About a third of the small suited aces go all in against a 4-bet as bluffs.
    static let fourBetBluffJam = 0.35
    static let wideReraiserMultiple = 1.8
    static let maxJamStackBigBlinds = 70.0
    static let deepStackBigBlinds = 70.0
    static let shortEffectiveBigBlinds = 40.0
    static let oversizedOpenBlinds = 6.0
    static let hugeOpenBlinds = 10.0
    static let maxOpenToLightReraise = 5.0
    static let largeThreeBetBlinds = 14.0
    static let maxThreeBetToBluffBlinds = 16.0
    /// Bluff caps from the research note's guardrails.
    static let floor = 1.0 / 3
    static let ceiling = 1.5
    static let trustedCeiling = 2.0

    /// The share of all starting hands a standard player opens from each seat.
    static func chartShare(_ position: Position) -> Double {
        switch position {
        case .underTheGun, .underTheGunPlusOne, .underTheGunPlusTwo: 0.15
        case .middle, .hijack: 0.19
        case .cutoff: 0.27
        case .button: 0.43
        case .smallBlind: 0.40
        case .bigBlind: 0
        }
    }
}
