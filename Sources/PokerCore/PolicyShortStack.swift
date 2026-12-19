extension RuleBasedPolicy {
    /// A tournament decision before the flop from `ShortStackChart`, or nil when the chart does not
    /// apply (a deep stack facing an ordinary raise, or nobody raised and the stack is not short).
    /// Deterministic: it takes no random draws, so the same spot always gets the same answer.
    func shortStackAction(in context: PolicyContext) -> PlayerAction? {
        guard let hand = try? HandClass(cards: context.holeCards) else { return nil }
        let legal = context.legalActions
        let mine = context.seats[context.seat]
        let width = personality.shortStackWidth
        let bigBlinds = context.stackInBigBlinds
        let short = bigBlinds <= ShortStackChart.allInOrFoldBigBlinds
        let midStack = !short && bigBlinds <= 25.0
        let passive: PlayerAction = legal.canCheck ? .check : .fold
        let raised = context.line.contains { $0.street == .preflop && $0.isAggressive }
        // Bubble ICM pressure (3 left, 2 paid): tighten calls and non-chip-leader shoves.
        let bubble = TournamentRules.isBubble(playersLeft: context.playersLeft)
        let averageStack =
            Double(context.seats.filter { !$0.isOut }.reduce(0) { $0 + $1.stack + $1.streetBet })
            / Double(max(1, context.playersLeft))
        let isBigStack = Double(mine.stack + mine.streetBet) > averageStack * 1.25
        let bubbleShoveScale = bubble ? (isBigStack ? 1.15 : 0.85) : 1.0
        let bubbleCallScale = bubble ? 0.78 : 1.0

        guard raised else {
            if short {
                let seat = ShortStackChart.Seat(position: mine.position, playersLeft: context.playersLeft)
                guard
                    ShortStackChart.goesAllIn(
                        hand, seat: seat, bigBlinds: bigBlinds, width: width.allIn * bubbleShoveScale)
                else {
                    return passive
                }
                return allIn(legal) ?? passive
            }
            // Mid-stack tournament (13–25 BB): open smaller (2.1 BB) instead of 2.5–3 BB.
            if midStack, let range = legal.raiseRange,
                StandardRanges.opening(for: mine.position)[hand] > 0
            {
                let openSize = Double(context.bigBlind) * 2.1
                return .raise(to: clamped(openSize, to: range))
            }
            return nil
        }
        guard let call = legal.callAmount else { return nil }
        let highest = context.seats.map(\.streetBet).max() ?? context.bigBlind
        let facingAllIn = context.seats.indices.contains {
            $0 != context.seat && !context.seats[$0].folded && context.seats[$0].isAllIn
                && context.seats[$0].streetBet > mine.streetBet
        }
        // Mid-stack (13–25 BB) facing a normal open: 3-bet shove strong pairs/broadways instead of bloating OOP.
        if midStack, !facingAllIn, context.preflopRaisers.count == 1, let shove = allIn(legal),
            Self.midStackReshoveHands.contains(hand)
        {
            return shove
        }
        // Only an all-in, a call that is all our chips, or a short stack's answer to any raise is chart play.
        guard facingAllIn || call >= mine.stack || short else { return nil }
        // A short stack never just calls an ordinary raise: it answers all in, so the whole stack is the cost.
        let cost = facingAllIn ? call : mine.stack
        let allInBigBlinds = Double(highest) / Double(context.bigBlind)
        guard
            ShortStackChart.callsAllIn(
                hand, call: cost, chips: mine.stack, allInBigBlinds: allInBigBlinds,
                width: width.call * bubbleCallScale)
        else { return .fold }
        if !facingAllIn, let shove = allIn(legal) { return shove }
        return .call
    }

    private static let midStackReshoveHands: Set<HandClass> = Set(
        ["AA", "KK", "QQ", "JJ", "TT", "99", "88", "77", "AKs", "AQs", "AJs", "AKo", "AQo", "KQs", "A5s"]
            .compactMap(HandClass.init))

    /// Every chip in: the largest legal raise, or a call when a raise is not allowed.
    private func allIn(_ legal: LegalActions) -> PlayerAction? {
        if let range = legal.raiseRange { return .raise(to: range.upperBound) }
        if legal.callAmount != nil { return .call }
        return nil
    }
}
