extension CoachGrader {
    static func adjustment(_ spot: CoachSpot, _ base: Plan, _ options: [CoachOption]) -> Plan {
        var plan = base
        plan.title = "Stay with the baseline"
        plan.reason =
            "This opponent uses sound starting hands and disciplined decisions, so there is no clear habit to target."
        guard let opponent = spot.relevantOpponent, opponent.personality != .solid else { return plan }
        // Short of chips, no habit turns a small raise or a call into a good play: all in or fold stands.
        if base.allInOrFold {
            plan.reason = "With this few chips the plan is the same against every player: all in or fold."
            return plan
        }
        let context = spot.context
        let chance = spot.chanceToWin
        let check = options.first { $0.action == .check }
        let call = options.first { $0.action == .call }
        let price =
            (try? PotOdds.price(call: context.legalActions.callAmount ?? 0, pot: context.potAvailableToCall)) ?? 0
        let value = min(
            CoachThresholds.maximumValueChance,
            CoachThresholds.valueChance + Double(max(0, spot.opponents.count - 1)) * CoachThresholds.extraOpponent)
        if opponent.personality.isPro {
            // A pro has no single leak to target: keep the baseline, and say what they are doing to you.
            var pro = base
            pro.title = "Stay with the baseline"
            pro.reason = "\(opponent.name) \(opponent.personality.proHabit). \(opponent.personality.counterTip)"
            if call != nil, let chance {
                pro.title = "Use the chance against this bet"
                pro.reason += " Your hand wins \(ChanceWording.estimate(chance)) of the time, \(assumption(spot))."
                if chance < price - CoachThresholds.closeMargin {
                    pro.reason += " The price is too high, so save your chips."
                }
            }
            if let habit = spot.read?.pressedHabit(in: spot) {
                pro.reason += " " + habit.explanation(withChance: chance != nil)
            }
            return pro
        }
        // Start a separate acceptable set: opponent advice must earn its own allowances.
        plan.acceptable = []
        plan.wagerCeiling = nil
        // Before the flop, an opponent's habits never turn an unplayable starting hand into a call.
        if context.board.isEmpty, spot.preflopRaiseCount > 0, let hand = try? HandClass(cards: context.holeCards),
            StandardRanges.limped[hand] == 0
        {
            plan.reason = "\(opponent.name)'s habits do not rescue a weak starting hand. Stay with the baseline here."
            return plan
        }
        if context.board.isEmpty && spot.preflopRaiseCount == 0 {
            adjustPreflop(spot, opponent: opponent, options: options, plan: &plan)
            return plan
        }
        guard let chance else { return plan }
        if call != nil {
            // Chance already reflects the bettor's hands. Keep the baseline's close-call
            // tolerance and acceptable actions; applying another style cushion double counts it.
            plan = base
            plan.title = "Use the chance against this bet"
            let habit: String
            switch opponent.personality {
            case .cautious: habit = "usually bets with strong hands"
            case .callsALot:
                habit = spot.facedRaise ? "raises only with strong hands" : "calls often but rarely bets or raises"
            case .aggressive, .wild: habit = "also bets weak hands and bluffs"
            case .solid: habit = "chooses bets carefully"
            case .bully, .relentless, .trapper, .reader, .needler: habit = opponent.personality.proHabit
            }
            plan.reason =
                "\(opponent.name) \(habit). \(HandWording.strength(hero: context.holeCards, board: context.board)) Your hand wins \(ChanceWording.estimate(chance)) of the time, \(assumption(spot))."
            if chance < price - CoachThresholds.closeMargin {
                plan.reason += " The price is too high, so save your chips."
            }
        } else if let check {
            adjustCheckedTo(spot, opponent: opponent, check: check, chance: chance, value: value, plan: &plan)
        }
        return plan
    }

    /// Habits can widen a late opening, but do not replace the starting-hand requirements.
    private static func adjustPreflop(
        _ spot: CoachSpot, opponent: CoachOpponent, options: [CoachOption], plan: inout Plan
    ) {
        let context = spot.context
        switch opponent.personality {
        case .cautious:
            plan.reason =
                "\(opponent.name) gives up readily. From a late seat, raising can take the blinds more often."
            if [.button, .cutoff, .smallBlind].contains(context.seats[context.seat].position),
                let hand = try? HandClass(cards: context.holeCards), StandardRanges.limped[hand] > 0,
                let raise = preferredRaise(spot, options)
            {
                plan.best = raise
                plan.title = "Raise more often from a late seat"
            }
        case .callsALot:
            plan.reason =
                "\(opponent.name) calls too often and rarely raises. Start with a real hand and raise larger for value; avoid bluffs."
        case .aggressive:
            plan.reason =
                "\(opponent.name) bets often, including bluffs. Start with sound hands and let strong hands face those bets."
        case .wild:
            plan.reason =
                "\(opponent.name) plays many weak hands. Wait for a real starting hand, then make larger value bets; avoid bluffs."
        case .solid, .bully, .relentless, .trapper, .reader, .needler: break
        }
    }

    /// Opponent habits change how a checked-to hand earns value or finds a bluff.
    private static func adjustCheckedTo(
        _ spot: CoachSpot, opponent: CoachOpponent, check: CoachOption,
        chance: Double, value: Double, plan: inout Plan
    ) {
        switch opponent.personality {
        case .callsALot:
            plan.reason = "\(opponent.name) calls too often and rarely raises."
            if chance >= value - CoachThresholds.callerValueDiscount {
                plan.best = bet(spot, fraction: CoachThresholds.mediumBet) ?? check
                plan.title = "Bet bigger with your good hands"
                plan.reason += " A larger bet gets paid by weaker hands."
                if chance < value { plan.reason += " Even this modest hand can get paid often enough." }
            } else {
                plan.best = check
                plan.restrictsAllowances = true
                plan.title = "Check: do not bluff a caller"
                plan.reason += " Do not bluff: this opponent seldom folds. Wait for a good hand."
            }
        case .cautious:
            plan.reason =
                "\(opponent.name) gives up readily after checking. A small bet can take the pot even with nothing."
            if spot.opponents.count == 1 {
                plan.best = bet(spot, fraction: CoachThresholds.smallBet) ?? check
                plan.title = "Bet small when this opponent checks"
            } else {
                plan.reason += " Other players still matter, so keep the baseline against this group."
            }
        case .aggressive:
            plan.best = check
            plan.title =
                chance >= value
                ? "Check and let the aggressive player bet" : "Check: avoid bluffing into aggression"
            plan.reason =
                "\(opponent.name) bets often, including bluffs. With a strong hand, checking gives those bluffs room to pay you; with a weak hand, avoid bluffing into this player."
        case .wild:
            plan.reason =
                "\(opponent.name) calls and bets with many weak hands. Wait for a real hand, bet large for value, and never bluff."
            plan.best = chance >= value ? bet(spot, fraction: CoachThresholds.largeBet) ?? check : check
            if chance < value { plan.restrictsAllowances = true }
            plan.title = chance >= value ? "Bet large with a real hand" : "Check and wait for a real hand"
        case .solid, .bully, .relentless, .trapper, .reader, .needler: break
        }
    }
}
