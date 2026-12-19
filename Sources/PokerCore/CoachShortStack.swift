extension CoachGrader {
    /// A tournament decision before the flop with no raise yet and at most `allInOrFoldBigBlinds`:
    /// the coach's baseline is all in or fold, from the same chart the table's players use.
    public static func isAllInOrFold(_ spot: CoachSpot) -> Bool {
        let context = spot.context
        return context.tournament && context.board.isEmpty && spot.preflopRaiseCount == 0
            && context.stackInBigBlinds <= ShortStackChart.allInOrFoldBigBlinds
    }

    /// A short tournament stack (`<= 12 BB`) facing a non-all-in raise: reshove all in or fold,
    /// rather than flat-calling with 100-BB cash ranges.
    public static func isShortStackFacingRaise(_ spot: CoachSpot) -> Bool {
        let context = spot.context
        return context.tournament && context.board.isEmpty && spot.preflopRaiseCount >= 1
            && !facesAllIn(spot) && context.stackInBigBlinds <= ShortStackChart.allInOrFoldBigBlinds
    }

    /// Reshove all in or fold when short-stacked against a tournament open.
    static func planShortStackFacingRaise(
        _ spot: CoachSpot, hand: HandClass, options: [CoachOption], passive: CoachOption, plan: inout Plan
    ) {
        let context = spot.context
        let mine = context.seats[context.seat]
        let stack = bigBlindsText(context.stackInBigBlinds)
        let callChips = context.legalActions.callAmount ?? 0
        let allIn =
            context.legalActions.raiseRange.map { option(.raise(to: $0.upperBound), context: context) }
            ?? options.first { $0.action == .call }
        plan.allInOrFold = true
        plan.lesson =
            "With \(bigBlindsText(ShortStackChart.allInOrFoldBigBlinds)) or fewer against a raise, go all in or fold. Calling leaves too few chips behind."
        let shouldShove = ShortStackChart.callsAllIn(
            hand, call: callChips, chips: mine.stack, allInBigBlinds: context.stackInBigBlinds)
        guard shouldShove, let allIn else {
            plan.best = passive
            plan.title = "Fold: all in or fold"
            plan.reason =
                "With \(stack) against a raise, flat-calling commits too much of your stack. This hand is not strong enough to go all in; wait for a better spot."
            return
        }
        plan.best = allIn
        plan.title = "Go all in over the raise"
        plan.reason =
            "With \(stack) against a raise, go all in rather than just calling: you apply maximum pressure and avoid playing a tiny stack after the flop."
        if let call = options.first(where: { $0.action == .call }), mine.position == .bigBlind {
            plan.acceptable.append(call)
        }
    }

    /// Whether another player still in the hand is all in for more than you have put in this round.
    static func facesAllIn(_ spot: CoachSpot) -> Bool {
        let context = spot.context
        let mine = context.seats[context.seat].streetBet
        return context.seats.indices.contains {
            $0 != context.seat && !context.seats[$0].folded && context.seats[$0].isAllIn
                && context.seats[$0].streetBet > mine
        }
    }

    /// "9 big blinds", "1 big blind": a stack in big blinds, rounded to the nearest whole one.
    public static func bigBlindsText(_ bigBlinds: Double) -> String {
        let whole = max(0, Int(bigBlinds.rounded()))
        return whole == 1 ? "1 big blind" : "\(whole) big blinds"
    }

    /// All in when the chart says so, otherwise fold (or check when it is free). Small raises and calls
    /// are never acceptable: they commit chips the stack cannot afford to fold afterwards.
    static func planAllInOrFold(
        _ spot: CoachSpot, hand: HandClass, options: [CoachOption], passive: CoachOption, plan: inout Plan
    ) {
        let context = spot.context
        let mine = context.seats[context.seat]
        let stack = bigBlindsText(context.stackInBigBlinds)
        let seat = ShortStackChart.Seat(position: mine.position, playersLeft: context.playersLeft)
        let place = mine.position == .underTheGun ? "under the gun" : "from the \(mine.position.rawValue.lowercased())"
        plan.allInOrFold = true
        plan.lesson =
            "With \(bigBlindsText(ShortStackChart.allInOrFoldBigBlinds)) or fewer, go all in or fold. A small raise or a call leaves you stuck."
        let allIn =
            context.legalActions.raiseRange.map { option(.raise(to: $0.upperBound), context: context) }
            ?? options.first { $0.action == .call }
        guard ShortStackChart.goesAllIn(hand, seat: seat, bigBlinds: context.stackInBigBlinds), let allIn else {
            plan.best = passive
            plan.title = context.legalActions.canCheck ? "Check: all in or fold" : "Fold: all in or fold"
            plan.reason =
                "With \(stack), go all in or fold. This hand is not strong enough to go all in \(place); wait for a better one."
            return
        }
        plan.best = allIn
        plan.title = "Go all in"
        plan.reason =
            "With \(stack), go all in or fold. This hand is strong enough to go all in \(place): the blinds are often yours at once, and when called you still have a fair chance. A small raise commits your chips anyway."
        // Folding a hand at the edge of the chart is a small mistake; folding one that goes all in even
        // from the earliest seat gives up a clear chance.
        let clear = ShortStackChart.goesAllIn(hand, seat: .early, bigBlinds: context.stackInBigBlinds)
        if !clear || context.legalActions.canCheck { plan.acceptable.append(passive) }
    }
}
