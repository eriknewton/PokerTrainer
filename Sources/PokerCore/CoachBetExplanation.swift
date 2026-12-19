import Foundation

extension CoachExplanation {
    static func checkedTo(_ spot: CoachSpot, played: PlayerAction, best: PlayerAction, adjusted: PlayerAction)
        -> Text
    {
        let context = spot.context
        let board = boardFacts(context.board)
        let share = comparison(spot)
        let holding = HandWording.strength(hero: context.holeCards, board: context.board)
        let name = spot.relevantOpponent?.name ?? "The other player"
        let caller = [.callsALot, .wild].contains(spot.relevantOpponent?.personality)
        let value = isWager(best) || caller && isWager(adjusted)
        if !value && (spot.chanceToWin ?? CoachThresholds.mediumChance) < CoachThresholds.mediumChance {
            var why = [holding]
            if caller {
                why.append("A bluff needs the other player to fold, but \(name) rarely folds.")
            } else if spot.opponents.count > 1 {
                why.append("A bluff must get all \(spot.opponents.count) opponents to fold before it wins the pot.")
            } else {
                why.append("A bluff can win this pot only if \(name) folds a better hand.")
            }
            if let draw = drawSentence(spot) { why.append(draw) } else { why.append(board.sentence) }
            let rule: CoachRule = caller ? .neverBluffACaller : .oneOpponentToBluff
            return Text(why: why, rule: rule)
        }
        if !value {
            var why = [holding]
            if let share { why += [share.behindSentence, share.aheadSentence] }
            why.append("Checking keeps the pot small; a bet can push out weaker hands while stronger ones continue.")
            return Text(why: why, rule: .betWhenWorseCalls)
        }
        var why = [holding]
        if let share { why.append(share.behindSentence) }
        let wager = amount(played) ?? amount(adjusted) ?? amount(best)
        let sizing = isWager(played) && amount(played) != amount(best) && !caller
        if sizing {
            why.append(board.sentence)
        } else if played == .check && adjusted == .check && spot.relevantOpponent?.personality == .aggressive {
            why.append("\(name) bets often, so checking can let weaker hands bluff into your strong hand.")
        } else {
            why.append(
                "\(name) can pay with weaker hands\(board.flush || board.straight ? " and draws" : ""), so a bet can earn more chips."
            )
        }
        if board.flush || board.straight, let wager, wager > 0 {
            appendDrawPrice(spot, board: board, wager: wager, played: played, why: &why)
        } else if board.straight {
            why.append("Checking lets a possible straight draw see the next card for free.")
        } else if !sizing {
            why.append(board.sentence)
        }
        let rule: CoachRule
        if caller && isWager(played) && amount(played) == amount(adjusted) {
            rule = .bigAgainstCallers
        } else if sizing {
            rule = .wetBigDrySmall
        } else {
            rule = .betWhenWorseCalls
        }
        return Text(why: why, rule: rule)
    }

    /// A drawing opponent's price depends on compatible holdings, including the known blockers.
    private static func appendDrawPrice(
        _ spot: CoachSpot, board: Board, wager: Int, played: PlayerAction, why: inout [String]
    ) {
        let context = spot.context
        let price = Double(wager) / (Double(context.pot) + Double(wager) * Double(PokerRules.holeCards))
        // A common four-card flush has nine completions before hidden-card exclusions.
        // Known hero cards can reduce that count, so derive it from compatible holdings.
        if let draw = commonDraw(spot, preferFlush: board.flush) {
            let count = draw.count
            if played == .check {
                why.append(
                    "Checking gives a possible \(draw.kind) draw a free next card; with the known cards here, \(count) unseen cards can complete it."
                )
            } else {
                why.append(
                    "A bet of \(wager) chips asks one caller to win \(ChanceWording.percent(price)) of the time; a possible \(draw.kind) draw with \(count) completing cards finishes about \(count * nextCardMultiplier)% on the next card, before any further bets."
                )
            }
        }
    }
}
