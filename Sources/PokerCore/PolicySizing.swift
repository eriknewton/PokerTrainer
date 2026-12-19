extension RuleBasedPolicy {
    func sizedAction<Generator: RandomNumberGenerator>(
        _ context: PolicyContext, fraction: Double,
        using generator: inout Generator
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

    func sizingFactor<Generator: RandomNumberGenerator>(using generator: inout Generator) -> Double {
        1 + Double.random(in: -skill.sizingNoise...skill.sizingNoise, using: &generator)
    }

    func clamped(_ desired: Double, to range: ClosedRange<Int>) -> Int {
        // Compare before converting: Double(Int.max) rounds up and cannot be converted back.
        if desired >= Double(range.upperBound) { return range.upperBound }
        if desired <= Double(range.lowerBound) { return range.lowerBound }
        return Int(desired.rounded(.down))
    }

    func fallback(_ legal: LegalActions) -> PlayerAction {
        if legal.canCheck { return .check }
        if legal.canFold { return .fold }
        if legal.callAmount != nil { return .call }
        if let range = legal.betRange { return .bet(range.lowerBound) }
        return .raise(to: legal.raiseRange!.lowerBound)
    }
}
