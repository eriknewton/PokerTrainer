/// An opponent that selects one of the supplied legal actions using only its private view.
public protocol PlayerPolicy: Sendable {
    /// Returns a legal decision. All stochastic choices must use the injected generator.
    func action<R: RandomNumberGenerator>(in context: PolicyContext, using generator: inout R) -> PlayerAction
}

/// One fast decision engine with five personalities and three accuracy levels.
/// Strong Solid is an equity-based heuristic, without hidden-card access or optimal-play claims.
public struct RuleBasedPolicy: PlayerPolicy, Sendable {
    /// The player's persistent behavioral character.
    public let personality: PlayerPersonality
    /// Accuracy and bet-sizing discipline.
    public let skill: PlayerSkill
    /// What this player has learned about the player they study (the pros study you). Built from
    /// public actions only; ignored by every style except the pros.
    public let read: PlayerRead?
    /// The seat whose habits `read` describes.
    public let target: Int
    /// What this player showed the target after a recent hand, if anything: a pro plays off that image
    /// for a while (research note, T18). Nil for every other style.
    public let image: ShownHand?

    /// Creates a policy with no internal random source or hidden state.
    public init(
        personality: PlayerPersonality, skill: PlayerSkill, read: PlayerRead? = nil, target: Int = 0,
        image: ShownHand? = nil
    ) {
        self.personality = personality
        self.skill = skill
        self.read = read
        self.target = target
        self.image = image
    }

    /// Chooses from the engine's legal actions; equity failures fall back to check/fold.
    /// Work is bounded by skill's fixed sample budget, never exact enumeration on this path.
    public func action<R: RandomNumberGenerator>(in context: PolicyContext, using generator: inout R) -> PlayerAction {
        action(in: context, estimate: nil, using: &generator)
    }

    // The inference path reuses public distributions, not decision outcomes. All decisions
    // still pass through these same rules; ordinary opponent play uses the original calculator.
    func action<Generator: RandomNumberGenerator>(
        in context: PolicyContext, estimate: PolicyEquitySampler?,
        using generator: inout Generator
    ) -> PlayerAction {
        decide(in: context, estimate: estimate, using: &generator).action
    }

    /// A decision and, for the pros, the pressure move it uses, so the coach can name it afterwards.
    public func decide<Generator: RandomNumberGenerator>(
        in context: PolicyContext, using generator: inout Generator
    ) -> PolicyDecision {
        decide(in: context, estimate: nil, using: &generator)
    }

    func decide<Generator: RandomNumberGenerator>(
        in context: PolicyContext, estimate: PolicyEquitySampler?,
        using generator: inout Generator
    ) -> PolicyDecision {
        // Tournament short stacks go all in or fold by the shared chart, for every style. Never at a cash
        // table: `tournament` is false there, so cash play and its random draws are exactly as before.
        if context.tournament, context.state == .preflop, let shortStack = shortStackAction(in: context) {
            return PolicyDecision(action: shortStack)
        }
        // The five original styles take exactly the draws they always took; only the pros differ.
        if personality.isPro { return proDecision(in: context, estimate: estimate, using: &generator) }
        return PolicyDecision(action: ruleAction(in: context, estimate: estimate, using: &generator))
    }

    func ruleAction<Generator: RandomNumberGenerator>(
        in context: PolicyContext, estimate: PolicyEquitySampler?,
        using generator: inout Generator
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
        return postflop(
            context, parameters: parameters, estimated: estimated, equity: equity,
            opponentCount: opponents.count, passive: passive, using: &generator)
    }

    /// Quiet raises use the unperturbed estimate as well as the mistaken estimate to protect their meaning.
    private func postflop<Generator: RandomNumberGenerator>(
        _ context: PolicyContext, parameters: PersonalityParameters, estimated: Double, equity: Double,
        opponentCount: Int, passive: PlayerAction, using generator: inout Generator
    ) -> PlayerAction {
        let legal = context.legalActions
        let call = legal.callAmount ?? 0
        // Cap all streets' contributions at what this seat can win after calling. The shared
        // equity remains a conservative full-field estimate, rather than separate side-pot equities.
        let price = (try? PotOdds.price(call: call, pot: context.potAvailableToCall)) ?? 1
        let inPosition = context.seats.indices.filter { $0 != context.seat && !context.seats[$0].folded }.allSatisfy {
            distanceFromButton($0, context) < distanceFromButton(context.seat, context)
        }
        let positionDiscount = inPosition ? Tuning.positionDiscount : 0
        if call > 0 && equity < price + parameters.foldMargin - positionDiscount { return passive }
        let facingBet = call > 0
        let threshold = facingBet ? parameters.facingBetRaiseThreshold : parameters.valueThreshold
        let frequency = facingBet ? parameters.facingBetRaiseFrequency : parameters.betFrequency
        let protectedRaise = facingBet && parameters.protectsRaiseStrength
        // A mistake never becomes a raise: the coach tells the player a quiet player's raise is a
        // strong hand, and the opponent must keep that promise even when judgment is wrong.
        let value = equity >= threshold && (!protectedRaise || estimated >= threshold)
        let bluffChance = parameters.bluffFrequency / Double(max(1, opponentCount * opponentCount))
        let bettingFrequency: Double
        if value {
            bettingFrequency = frequency
        } else if protectedRaise {
            bettingFrequency = 0
        } else {
            bettingFrequency = bluffChance
        }
        let shouldBet = Double.random(in: 0..<1, using: &generator) < bettingFrequency
        if shouldBet, let aggressive = sizedAction(context, fraction: parameters.betSize, using: &generator) {
            return aggressive
        }
        if legal.canCheck { return .check }
        if legal.callAmount != nil { return .call }
        return passive
    }

    private func distanceFromButton(_ seat: Int, _ context: PolicyContext) -> Int {
        (seat - context.button - 1 + context.seats.count) % context.seats.count
    }
}
