import Foundation
import PokerCore

extension GameSession {
    nonisolated static func calculateAdvice(
        context: PolicyContext, opponents: [OpponentSettings], bettorSeat: Int?,
        wager: PolicyObservation? = nil,
        preflopEvidence: [Int: PolicyObservation] = [:],
        wagerHands: [WeightedCombination]? = nil, read: PlayerRead? = nil, images: [Int: ShownHand] = [:],
        seed: UInt64
    ) -> CallAdvice? {
        var random = SeededGenerator(seed: seed)
        let preflop = context.board.isEmpty
        let highest = context.seats.map(\.streetBet).max() ?? 0
        // An unraised pot before the flop is a starting-hand question, answered by the chart, not by pot odds.
        if preflop && highest <= context.bigBlind { return nil }
        // Before the flop only players who have matched the raise are in the pot; the rest may still fold.
        let live = opponents.filter { opponent in
            let seat = context.seats[opponent.id]
            return !seat.folded && (!preflop || seat.streetBet == highest || seat.isAllIn)
        }
        let bettor = live.first { $0.id == bettorSeat } ?? live.first
        var betting: BettingRangeResult?
        let assumptions = live.map { opponent -> EquityOpponent in
            // The read on you and any hand this seat just showed you go in too, so a pro's bet is read the
            // way that pro actually bets against you right now: must match `policy(for:)` in GameSession+Pros.
            let policy = RuleBasedPolicy(
                personality: opponent.personality, skill: opponent.skill, read: read, target: TableSettings.humanSeat,
                image: images[opponent.id])
            if context.legalActions.callAmount != nil, let wager, wager.context.seat == opponent.id,
                wager.context.state == context.state
            {
                if let wagerHands {
                    betting = BettingRangeResult(
                        combinations: wagerHands, usedFallback: false, conditionedOnAction: true)
                    return .weighted(wagerHands)
                }
                betting = try? policy.bettingRange(
                    for: context.seats[opponent.id].position,
                    context: wager.context, action: wager.action, excluding: context.holeCards,
                    preflop: preflopEvidence[opponent.id], seed: seed)
                if let betting { return betting.opponent }
            }
            return .range(policy.playingRange(for: context.seats[opponent.id].position))
        }
        let call = context.legalActions.callAmount ?? 0
        guard let bettor,
            let equity = try? EquityCalculator.calculate(
                hero: context.holeCards, board: context.board, opponents: assumptions,
                sampleCount: Timing.equitySamples, exactThreshold: 0, using: &random),
            let comparison = try? PotOdds.compare(equity: equity.equity, call: call, pot: context.potAvailableToCall)
        else { return nil }
        var advice = CallAdvice(
            equity: equity.equity, opponentCount: live.count, price: comparison.requiredEquity,
            // Never claim to have read a bet when the full playing assumption was used.
            assumption: adviceAssumption(betting: betting, bettor: bettor, live: live),
            // Facing a bet this is only the price; `callSentence` adds the conclusion once the coach's
            // view of the decision has the chance to win, so the two cannot disagree.
            verdict: call > 0
                ? pricePaid(call: call, pot: context.potAvailableToCall)
                : "Checking is free. A bet should get paid by weaker hands or make better hands fold.")
        if let index = live.firstIndex(where: { $0.id == bettor.id }) { advice.opponentHands = assumptions[index] }
        advice.outs = HandOuts.count(hero: context.holeCards, board: context.board)
        return advice
    }

    nonisolated private static func pricePaid(call: Int, pot: Int) -> String {
        "You pay \(call) to win \(pot + call)."
    }

    /// The readout's conclusion about a call, worded from the coach's own grading of it.
    nonisolated static func callSentence(_ guidance: CallGuidance) -> String {
        if guidance.fromStartingHands {
            switch guidance.play {
            case .call: return "This is a standard hand to continue with here, so a call makes sense."
            case .either: return "This hand is close here: calling or folding is reasonable."
            case .fold:
                return
                    "Standard play is to fold this hand. The price leaves out the bets still to come."
            case .raise: return "This is a strong starting hand: the standard play is to raise."
            }
        }
        switch guidance.play {
        case .call: return "Your chance beats the price, so a call makes sense."
        case .either: return "Your chance is about the same as the price, so it is close."
        case .fold: return "Your chance is below the price, so a fold makes sense."
        case .raise: return "Your chance is well above the price: the standard play is to raise."
        }
    }

    nonisolated private static func adviceAssumption(
        betting: BettingRangeResult?, bettor: OpponentSettings, live: [OpponentSettings]
    ) -> String {
        if let betting {
            let primary = betting.assumption(name: bettor.name)
            guard live.count > 1 else { return primary }
            let others =
                live.count == 2
                ? "the other player usually plays" : "the other \(live.count - 1) players usually play"
            return String(primary.dropLast()) + ", and the hands \(others)."
        }
        switch live.count {
        case 1: return "Against the hands \(bettor.name) usually plays."
        case 2: return "Against the hands \(bettor.name) and \(live.first { $0.id != bettor.id }!.name) usually play."
        default: return "Against the hands \(bettor.name) and \(live.count - 1) others usually play."
        }
    }
}
