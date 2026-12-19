/// Pure deterministic rule-based guide. No random work or UI dependencies.
public enum CoachGrader {
    struct Plan {
        var best: CoachOption
        var acceptable: [CoachOption] = []
        var title: String
        var reason: String
        var lesson: String
        var weakTag = "Risks too many chips"
        var bestIsReasonable = false
        /// Any bet or raise up to this total is a reasonable size, even when it is not the best one.
        var wagerCeiling: Int?
        /// True when the plan comes from the starting-hand charts, not from chance against price.
        var usesStartingHands = false
        /// A tournament short stack first in: the plan is all in or fold (`ShortStackChart`).
        var allInOrFold = false
        /// When true, this opponent adjustment deliberately forbids baseline bluffs/allowances.
        var restrictsAllowances = false
    }

    /// Grades an action against the baseline and the relevant opponent's habits.
    public static func grade(spot: CoachSpot, played: PlayerAction) -> CoachGrade {
        grade(spot: spot, played: played, openingRange: nil)
    }

    // A range seam for authored partial-weight cases; live callers always use StandardRanges.
    static func grade(spot: CoachSpot, played: PlayerAction, openingRange: HandRange?) -> CoachGrade {
        let options = options(for: spot)
        let baseline = baseline(spot, options, openingRange: openingRange)
        var adjusted = adjustment(spot, baseline, options)
        let playedOption = option(played, context: spot.context)
        let baselineMatch = matches(playedOption, baseline.best)
        let adjustedMatch = matches(playedOption, adjusted.best)
        var verdict = verdict(playedOption, baseline: baseline, adjusted: adjusted)
        if spot.timedOut && verdict == .wellPlayed { verdict = .reasonable }
        if adjustedMatch && !baselineMatch {
            adjusted.reason +=
                isWager(played)
                ? " Your size was the better play against \(spot.relevantOpponent?.name ?? "this opponent")."
                : " Your play was the better choice against \(spot.relevantOpponent?.name ?? "this opponent")."
        }
        let name = spot.relevantOpponent?.name ?? "the remaining players"
        let result = optionRows(
            options, spot: spot, played: played, playedOption: playedOption,
            baseline: baseline, adjusted: adjusted, verdict: verdict)
        let explanation = CoachExplanation.make(
            spot, played: played, best: baseline.best.action, adjusted: adjusted.best.action)
        let habitAlreadyExplained = [.believeQuietBettors, .payOffBluffers, .neverBluffACaller, .bigAgainstCallers]
            .contains(explanation.rule)
        let sameAdvice =
            baseline.best.action == adjusted.best.action
            && (spot.relevantOpponent?.personality == .solid || habitAlreadyExplained)
        let lesson =
            spot.relevantOpponent?.personality == .callsALot && spot.context.legalActions.callAmount == nil
                && (spot.chanceToWin ?? CoachThresholds.valueChance) < CoachThresholds.valueChance
                    - CoachThresholds.callerValueDiscount
            ? "Do not bluff a caller: save your bets for hands that weaker hands can pay." : baseline.lesson
        return CoachGrade(
            why: explanation.why, whatWouldChangeIt: explanation.change, rule: explanation.rule,
            repeatsBaseline: sameAdvice, verdict: verdict,
            headline: headline(played, context: spot.context, timedOut: spot.timedOut),
            strength: strength(spot),
            baseline: .init(title: baseline.title, reason: baseline.reason, best: baseline.best),
            opponentName: name, adjustment: .init(title: adjusted.title, reason: adjusted.reason, best: adjusted.best),
            options: result,
            lesson: lesson,
            chanceToWin: spot.chanceToWin, assumption: spot.assumption)
    }

    /// The one place a play is judged against the two plans. The live readout asks the same
    /// question through `callGuidance`, so what it says before a decision matches the verdict after.
    static func verdict(_ played: CoachOption, baseline: Plan, adjusted: Plan) -> CoachVerdict {
        let baselineMatch = matches(played, baseline.best)
        let adjustedMatch = matches(played, adjusted.best)
        if (baselineMatch && !baseline.bestIsReasonable) || (adjustedMatch && !adjusted.bestIsReasonable) {
            return .wellPlayed
        }
        if baselineMatch || adjustedMatch || acceptable(played, baseline: baseline, adjusted: adjusted) {
            return .reasonable
        }
        return .costly
    }

    // A size is judged with tolerance; when the opponent adjustment explicitly restricts allowances
    // (such as forbidding bluffs against a calling station), baseline allowances do not override it.
    private static func acceptable(_ item: CoachOption, baseline: Plan, adjusted: Plan) -> Bool {
        if adjusted.restrictsAllowances {
            return adjusted.acceptable.contains(where: { matches(item, $0) })
                || within(item, adjusted.wagerCeiling)
        }
        return (baseline.acceptable + adjusted.acceptable).contains(where: { matches(item, $0) })
            || within(item, baseline.wagerCeiling) || within(item, adjusted.wagerCeiling)
    }

    /// Keeps the comparison short while retaining the played action and each plan's allowances.
    private static func optionRows(
        _ options: [CoachOption], spot: CoachSpot, played: PlayerAction, playedOption: CoachOption,
        baseline: Plan, adjusted: Plan, verdict: CoachVerdict
    ) -> [CoachOptionRow] {
        var rows = options
        if spot.context.legalActions.contains(played), !rows.contains(where: { $0.action == played }) {
            rows.append(playedOption)
        }
        let name = spot.relevantOpponent?.name ?? "the remaining players"
        // Show the two recommendations first, then the played action and the simple alternatives
        // (fold, check, call). Other sizes are left out so the comparison stays short.
        let preferred = [baseline.best.action, adjusted.best.action]
        rows =
            rows.filter { preferred.contains($0.action) }.sorted {
                (preferred.firstIndex(of: $0.action) ?? preferred.count)
                    < (preferred.firstIndex(of: $1.action) ?? preferred.count)
            } + rows.filter { !preferred.contains($0.action) && ($0.action == played || !isWager($0.action)) }
        return rows.map { item in
            var tags: [String] = []
            // Tags name one row each, so they use the exact recommended action, not the size tolerance.
            if item.action == baseline.best.action { tags.append("Baseline best") }
            if item.action == adjusted.best.action { tags.append("Best against \(name)") }
            if item.action == played { tags.append("Your play") }
            if tags.isEmpty || tags == ["Your play"] {
                if item.action == played {
                    if verdict == .costly {
                        tags.append(costTag(item, baseline: baseline, spot: spot))
                    } else if verdict == .wellPlayed {
                        tags.append("Close to the best size")
                    } else {
                        tags.append("Reasonable")
                    }
                } else {
                    tags.append(
                        acceptable(item, baseline: baseline, adjusted: adjusted)
                            ? "Reasonable" : costTag(item, baseline: baseline, spot: spot))
                }
            }
            return CoachOptionRow(option: item, tags: tags, isPlayedAction: item.action == played)
        }
    }

    private static func within(_ option: CoachOption, _ ceiling: Int?) -> Bool {
        guard let ceiling, let amount = amount(option.action) else { return false }
        return amount <= ceiling
    }
    private static func matches(_ lhs: CoachOption, _ rhs: CoachOption) -> Bool {
        switch (lhs.action, rhs.action) {
        case (.bet(let playedAmount), .bet(let recommendedAmount)):
            return abs(Double(playedAmount) - Double(recommendedAmount))
                <= max(CoachThresholds.sizingChipSlack, Double(recommendedAmount) * CoachThresholds.sizingTolerance)
        case (.raise(let playedAmount), .raise(let recommendedAmount)):
            return abs(Double(playedAmount) - Double(recommendedAmount))
                <= max(CoachThresholds.sizingChipSlack, Double(recommendedAmount) * CoachThresholds.raiseTolerance)
        default: return lhs.action == rhs.action
        }
    }
    private static func costTag(_ option: CoachOption, baseline: Plan, spot: CoachSpot) -> String {
        if baseline.allInOrFold, option.action == .call { return "Just calls: all in or fold" }
        let mine = spot.context.seats[spot.context.seat]
        if baseline.allInOrFold, let chips = amount(option.action), chips < mine.stack + mine.streetBet {
            return "Small raise: all in or fold"
        }
        if option.action == .fold {
            return spot.context.legalActions.canCheck ? "Gives up free cards" : "Folds too many winners"
        }
        if option.action == .check { return "Gives up value" }
        if option.action == .call { return "Pays too much" }
        if spot.context.board.isEmpty { return "Risks a weak hand" }
        if spot.context.legalActions.callAmount == nil, spot.opponents.count > 1,
            let chance = spot.chanceToWin, chance < CoachThresholds.mediumChance
        {
            return "Bluffs too many players"
        }
        return "Risks too many chips"
    }
    private static func headline(_ action: PlayerAction, context: PolicyContext, timedOut: Bool) -> String {
        let text: String
        switch action {
        case .fold: text = "You folded"
        case .check: text = "You checked"
        case .call: text = "You called \(context.legalActions.callAmount ?? 0)"
        case .bet(let amount): text = "You bet \(amount)"
        case .raise(let amount): text = "You raised to \(amount)"
        }
        return timedOut ? "Time ran out: " + text.lowercased() : text
    }
    private static func strength(_ spot: CoachSpot) -> String {
        var text = HandWording.strength(hero: spot.context.holeCards, board: spot.context.board)
        if let chance = spot.chanceToWin {
            text += " Your chance to win is \(ChanceWording.estimate(chance)), \(assumption(spot))."
        }
        return text
    }
}
