extension CoachGrader {
    /// The grade a play would get, worked out before it is played, for the "what if" preview.
    ///
    /// Invariant: the verdict, reasons and option tags are exactly `grade(spot:played:)`'s, so what the
    /// preview says before a decision can never disagree with the grade after it. Only the headline is
    /// reworded ("If you bet 8" rather than "You bet 8").
    ///
    /// Returns nil for an illegal play, and until the spot can be judged on its merits: away from the
    /// starting-hand charts a plan with no chance estimate accepts every option, which would read as
    /// "this is fine" for anything.
    public static func preview(spot: CoachSpot, played: PlayerAction) -> CoachGrade? {
        guard spot.context.legalActions.contains(played), canPreview(spot) else { return nil }
        let graded = grade(spot: spot, played: played)
        return CoachGrade(
            why: graded.why, whatWouldChangeIt: graded.whatWouldChangeIt, rule: graded.rule,
            repeatsBaseline: graded.repeatsBaseline, verdict: graded.verdict,
            headline: previewHeadline(played, context: spot.context), strength: graded.strength,
            baseline: graded.baseline, opponentName: graded.opponentName, adjustment: graded.adjustment,
            options: graded.options, lesson: graded.lesson, chanceToWin: graded.chanceToWin,
            assumption: graded.assumption)
    }

    /// Whether the spot has what grading needs: a chance estimate, or a starting-hand chart question.
    /// Must match the guard in `callGuidance`, which asks the same question for the call readout.
    public static func canPreview(_ spot: CoachSpot) -> Bool {
        spot.chanceToWin != nil || baseline(spot, options(for: spot), openingRange: nil).usesStartingHands
    }

    /// The raise the coach treats as standard here (an opening raise, or three times the bet faced).
    public static func standardRaise(spot: CoachSpot) -> PlayerAction? {
        // A tournament short stack's only raise is all in; the preview asks about that one.
        if isAllInOrFold(spot), let range = spot.context.legalActions.raiseRange { return .raise(to: range.upperBound) }
        return preferredRaise(spot, []).map(\.action)
    }

    /// Every representative play with its label, for the chat coach's picture of the table.
    public static func previewOptions(spot: CoachSpot) -> [(label: String, grade: CoachGrade)] {
        options(for: spot).compactMap { option in preview(spot: spot, played: option.action).map { (option.label, $0) }
        }
    }

    private static func previewHeadline(_ action: PlayerAction, context: PolicyContext) -> String {
        switch action {
        case .fold: "If you fold"
        case .check: "If you check"
        case .call: "If you call \(context.legalActions.callAmount ?? 0)"
        case .bet(let amount): "If you bet \(amount)"
        case .raise(let amount): "If you raise to \(amount)"
        }
    }
}
