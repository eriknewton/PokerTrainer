extension CoachGrader {
    static func chancePlan(
        _ spot: CoachSpot, _ options: [CoachOption], passive: CoachOption,
        call: CoachOption, raise: CoachOption, price: Double
    ) -> Plan {
        let context = spot.context
        let title = context.legalActions.canCheck ? "Check" : "Fold"
        var plan = Plan(
            best: passive, title: title, reason: "Check and keep the pot small.",
            lesson: "Chance versus price tells you whether a call is worth paying for.")
        guard let chance = spot.chanceToWin else {
            plan.reason =
                "A chance-to-win estimate is unavailable, so this guide cannot reliably compare chance with price."
            plan.acceptable = options
            return plan
        }
        let extra = Double(max(0, spot.opponents.count - 1)) * CoachThresholds.extraOpponent
        let value = min(CoachThresholds.maximumValueChance, CoachThresholds.valueChance + extra)
        let veryStrong = min(CoachThresholds.maximumValueChance, CoachThresholds.raiseChance + extra)
        if context.legalActions.callAmount != nil {
            planFacingBet(
                spot, chance: chance, price: price, value: value, veryStrong: veryStrong,
                passive: passive, call: call, raise: raise, plan: &plan)
        } else {
            planCheckedTo(
                spot, chance: chance, value: value, veryStrong: veryStrong,
                passive: passive, plan: &plan)
        }
        // Only worth saying where betting or raising is a live question, not on a plain fold.
        if spot.opponents.count > 1,
            context.legalActions.callAmount == nil || chance > price + CoachThresholds.closeMargin
        {
            plan.reason +=
                " With \(spot.opponents.count) opponents still in the hand, value bets and raises need a stronger hand."
        }
        return plan
    }

    /// Calling compares chance with price before allowing a stronger hand to raise for value.
    private static func planFacingBet(
        _ spot: CoachSpot, chance: Double, price: Double, value: Double, veryStrong: Double,
        passive: CoachOption, call: CoachOption, raise: CoachOption, plan: inout Plan
    ) {
        let context = spot.context
        let comparison =
            "A chance to win of \(ChanceWording.estimate(chance)), \(assumption(spot)), compares with a price to call of \(percent(price))."
        plan.reason = comparison
        let drawOuts =
            context.state == .river
            ? 0 : (HandOuts.count(hero: context.holeCards, board: context.board)?.outs ?? 0)
        let strongDraw = drawOuts >= 8
        let bubbleTightening =
            context.tournament && TournamentRules.isBubble(playersLeft: context.playersLeft) && facesAllIn(spot)
            ? 0.05 : 0.0
        let effectivePrice = min(0.95, price + bubbleTightening)
        // Out of position on the flop with deep stacks, future bets make thin calls borderline.
        let oopFlopMarginal =
            context.state == .flop && !context.actsLast && context.stackToPot >= 4.0 && !strongDraw
        if chance > effectivePrice + CoachThresholds.closeMargin {
            plan.best = chance >= veryStrong && isWager(raise.action) ? raise : call
            plan.title =
                plan.best == raise && isWager(raise.action)
                ? "Raise to get paid by weaker hands" : "Call: your chance beats the price"
            if plan.best != call { plan.acceptable.append(call) }
            if oopFlopMarginal && chance <= effectivePrice + CoachThresholds.closeMargin + 0.04 {
                plan.acceptable.append(passive)
            }
            // A strong hand may raise for value at any ordinary size; a very strong one (or low SPR) at any size.
            if chance >= veryStrong {
                plan.wagerCeiling = context.legalActions.raiseRange?.upperBound
            } else if chance >= value || (context.stackToPot <= 2.0 && chance >= 0.55) {
                plan.wagerCeiling =
                    context.stackToPot <= 2.0
                    ? context.legalActions.raiseRange?.upperBound : potRaise(spot)
            } else if strongDraw && spot.opponents.count == 1 && chance >= 0.32 {
                // Strong draws (8+ cards to improve) can reasonably semi-bluff raise heads-up.
                plan.wagerCeiling = potRaise(spot)
            }
            plan.weakTag = "Gives up winning chances"
        } else if chance >= effectivePrice - CoachThresholds.closeMargin {
            plan.best = call
            plan.bestIsReasonable = true
            plan.acceptable = [passive]
            if strongDraw && spot.opponents.count == 1 && chance >= 0.32 {
                plan.wagerCeiling = potRaise(spot)
            }
            plan.title = "Calling or folding is reasonable"
            plan.reason += " The comparison is close; either choice is reasonable."
        } else {
            plan.title = "Fold: the price is too high"
            if strongDraw && spot.opponents.count == 1 && chance >= 0.32 {
                plan.wagerCeiling = potRaise(spot)
            }
            plan.reason += " Calling pays too much for this chance."
            plan.weakTag = "Pays too much"
        }
        if context.state == .river {
            plan.reason += " There are no more cards to come."
        } else if let draw = try? DrawOuts.count(hero: context.holeCards, board: context.board) {
            let count = draw.flush.union(draw.openEndedStraight).union(draw.gutshotStraight).count
            if count > 0 {
                plan.reason +=
                    " There are \(count) cards that complete your draw on the next card; completing it does not guarantee a win."
            }
        }
    }

    /// Without a price to call, board texture and hand strength determine the value-bet allowance.
    private static func planCheckedTo(
        _ spot: CoachSpot, chance: Double, value: Double, veryStrong: Double,
        passive: CoachOption, plan: inout Plan
    ) {
        let context = spot.context
        plan.lesson = "Bet size should make weaker hands pay while controlling how many chips you risk."
        let small = bet(spot, fraction: CoachThresholds.smallBet) ?? passive
        if chance >= value {
            if context.state == .river {
                let medium = bet(spot, fraction: CoachThresholds.mediumBet) ?? small
                let large = bet(spot, fraction: CoachThresholds.largeBet) ?? medium
                if chance >= veryStrong {
                    plan.best = medium
                    plan.acceptable = [small, large]
                    plan.title = "Bet about two thirds of the pot"
                    plan.reason =
                        "There are no more cards to come. With a very strong hand, bet bigger so weaker made hands pay you off."
                    plan.wagerCeiling = context.legalActions.betRange?.upperBound
                } else {
                    plan.best = small
                    plan.acceptable = [medium]
                    plan.title = "Bet small, about a third of the pot"
                    plan.reason = "There are no more cards to come. A small bet can get paid by weaker made hands."
                    plan.wagerCeiling = amount(large.action)
                }
                plan.weakTag = "Gives up value"
                return
            }
            let wet = wetBoard(context.board)
            let fraction = wet ? CoachThresholds.mediumBet : CoachThresholds.smallBet
            plan.best = bet(spot, fraction: fraction) ?? passive
            plan.title = wet ? "Bet about two thirds of the pot" : "Bet small, about a third of the pot"
            plan.reason =
                wet
                ? "The board allows drawing hands. Bet about two thirds so drawing hands pay to continue."
                : "This is a dry board, with no flush or straight draws possible. A small bet lets weaker hands pay to continue."
            plan.weakTag = "Gives up value"
            // Any ordinary size is a fine value bet; only a very strong hand can bet more than the pot.
            plan.wagerCeiling =
                chance >= veryStrong
                ? context.legalActions.betRange?.upperBound
                : bet(spot, fraction: CoachThresholds.largeBet).flatMap { amount($0.action) }
        } else if chance >= CoachThresholds.mediumChance {
            plan.title = "Check with a medium-strength hand"
            plan.acceptable = [small]
            plan.wagerCeiling = bet(spot, fraction: CoachThresholds.thinBetCeiling).flatMap { amount($0.action) }
            plan.reason = "Checking controls the pot with a hand that can still win; a small bet is also reasonable."
        } else {
            plan.title = "Check with a weak hand"
            plan.reason = "A bet would be a bluff: it needs other players to fold."
            let strongDraw =
                context.state != .river
                && (HandOuts.count(hero: context.holeCards, board: context.board)?.outs ?? 0) >= 8
            if spot.opponents.count == 1 {
                let drawBet = bet(spot, fraction: CoachThresholds.mediumBet) ?? small
                plan.acceptable = strongDraw ? [small, drawBet] : [small]
                plan.wagerCeiling =
                    bet(spot, fraction: strongDraw ? CoachThresholds.mediumBet : CoachThresholds.thinBetCeiling)
                    .flatMap { amount($0.action) }
                plan.reason +=
                    strongDraw
                    ? " With many cards to improve against one player, betting up to two thirds of the pot is reasonable."
                    : " A small bluff against one player is reasonable."
            } else {
                plan.reason += " Bluffing into several players is costly because all of them must fold."
            }
        }
    }

    private static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private static func wetBoard(_ board: [Card]) -> Bool {
        guard board.count < PokerRules.riverBoardCards else { return false }
        if Suit.allCases.contains(where: { suit in
            board.filter { $0.suit == suit }.count >= CoachThresholds.wetSuitCount
        }) {
            return true
        }
        var ranks = Set(board.map { $0.rank.rawValue })
        if ranks.contains(Rank.ace.rawValue) { ranks.insert(Rank.two.rawValue - 1) }
        // Three or more board ranks in a 5-rank straight window means real straight texture.
        let threeInWindow = (Rank.two.rawValue - 1...Rank.ten.rawValue).contains { low in
            ranks.filter { (low..<(low + PokerRules.cardsPerHand)).contains($0) }.count >= 3
        }
        if threeInWindow { return true }
        // Two closely connected non-ace-wheel ranks (gap <= 2, e.g. 9-8 or J-9) create open-ended draws.
        let sorted = board.map(\.rank.rawValue).sorted()
        for index in 0..<(sorted.count - 1) {
            let gap = sorted[index + 1] - sorted[index]
            if gap > 0 && gap <= 2 { return true }
        }
        return false
    }
}
