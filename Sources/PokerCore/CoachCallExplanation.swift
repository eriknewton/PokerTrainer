import Foundation

extension CoachExplanation {
    private static let evenChipTolerance = 1.0
    private static let allInMultiplier = 4
    static func priceSentence(_ spot: CoachSpot) -> String {
        let facts = CoachCallFacts(spot: spot)
        return
            "You pay \(facts.call) to win a pot that will be \(facts.potAfterCall), so you need to win \(ChanceWording.percent(facts.price)) of the time."
    }
    private static func assumption(_ spot: CoachSpot) -> String {
        let text = spot.assumption.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(
            in: CharacterSet(charactersIn: "."))
        return text.isEmpty ? "Under the available opponent estimate" : capital(text)
    }
    static func drawSentence(_ spot: CoachSpot) -> String? {
        let context = spot.context
        // The same count as the outs line at the table (`HandOuts`), limited to straights and flushes.
        guard let outs = HandOuts.count(hero: context.holeCards, board: context.board) else { return nil }
        let draws = outs.groups.filter { [.straight, .flush, .straightFlush].contains($0.category) }
        let count = draws.reduce(0) { $0 + $1.cards.count }
        guard count > 0 else { return nil }
        let allIn =
            context.seats[context.seat].stack == context.legalActions.callAmount
            || spot.opponents.allSatisfy { context.seats[$0.seat].isAllIn }
        let both = context.board.count == PokerRules.flopBoardCards && allIn
        let multiplier = both ? allInMultiplier : nextCardMultiplier
        let kind = draws.count == 1 && draws[0].category != .straightFlush ? draws[0].name.lowercased() : "draw"
        return
            "\(count) cards complete your \(kind); with \(both ? "both cards guaranteed" : "the next card only") that is about \(count) × \(multiplier) = \(count * multiplier)% to complete it, which does not guarantee a win."
    }
    static func facingBet(_ spot: CoachSpot, played: PlayerAction) -> Text {
        let context = spot.context
        let facts = CoachCallFacts(spot: spot)
        var why = [priceSentence(spot)]
        guard let chance = spot.chanceToWin else {
            why.append("There is no reliable chance estimate for this decision, so the price alone cannot settle it.")
            return Text(why: why, rule: .halfPotQuarter)
        }
        why.append("\(assumption(spot)), your hand wins \(ChanceWording.estimate(chance)) of the time.")
        let draw = drawSentence(spot)
        if let draw { why.append(draw) } else if let share = comparison(spot)?.aheadSentence { why.append(share) }
        if let average = facts.averageChips {
            let result: String
            if abs(average) <= evenChipTolerance {
                result = "breaks about even"
            } else {
                result = "\(average > 0 ? "wins" : "loses") about \(Int(abs(average).rounded())) chips"
            }
            why.append(
                "On average this call \(result)\(played == .fold && average > evenChipTolerance ? ", so folding gives those up" : ""), assuming those hands and no more betting."
            )
        }
        var change: String?
        if let boundary = facts.largestPayingBet {
            if chance < facts.price && boundary < facts.call {
                change =
                    "A call would pay if the bet were \(boundary) chips or less, assuming the same hands and no more betting."
            } else if chance >= facts.price {
                change =
                    "It stops paying if the bet is more than \(boundary) chips, assuming the same hands and no more betting."
            }
        }
        let pair = (try? HandEvaluator.evaluate(context.holeCards + context.board).category) == .onePair
        let rule: CoachRule
        if draw != nil {
            rule = .twoAndFour
        } else if spot.facedRaise && context.board.count >= PokerRules.turnBoardCards && pair {
            rule = .onePairVersusRaise
        } else if (spot.relevantOpponent?.personality == .cautious
            || spot.relevantOpponent?.personality == .callsALot && spot.facedRaise) && chance < facts.price
        {
            rule = .believeQuietBettors
        } else if [.aggressive, .wild].contains(spot.relevantOpponent?.personality) && pair && chance > facts.price {
            rule = .payOffBluffers
        } else {
            rule = .halfPotQuarter
        }
        return Text(why: why, change: change, rule: rule)
    }
}
