/// What the coach will say about calling the bet now faced, for the readout shown before the decision.
public struct CallGuidance: Sendable, Equatable {
    public enum Play: Sendable, Equatable {
        /// Calling is sound and folding is not.
        case call
        /// Calling and folding are both sound.
        case either
        /// Calling would be graded costly; folding is sound.
        case fold
        /// Neither calling nor folding is sound: the standard play is to raise.
        case raise
    }
    public let play: Play
    /// True when the standard play comes from the starting-hand charts (before the flop), where the
    /// price to call says little because most of the betting is still to come.
    public let fromStartingHands: Bool
}

extension CoachGrader {
    /// Grades a call and a fold exactly as `grade` would, without anything having been played.
    ///
    /// Invariant: the readout must never recommend a play the coach then grades costly. It holds
    /// because this asks `verdict`, the same function `grade` uses, about the same two plans.
    /// Returns nil when there is no bet to call, or when the plan would compare chance with price
    /// and no chance estimate exists yet.
    public static func callGuidance(spot: CoachSpot) -> CallGuidance? {
        let context = spot.context
        guard context.legalActions.callAmount != nil else { return nil }
        let options = options(for: spot)
        let baseline = baseline(spot, options, openingRange: nil)
        guard baseline.usesStartingHands || spot.chanceToWin != nil else { return nil }
        let adjusted = adjustment(spot, baseline, options)
        func sound(_ action: PlayerAction) -> Bool {
            verdict(option(action, context: context), baseline: baseline, adjusted: adjusted) != .costly
        }
        let play: CallGuidance.Play
        switch (sound(.call), sound(.fold)) {
        case (true, true): play = .either
        case (true, false): play = .call
        case (false, true): play = .fold
        case (false, false): play = .raise
        }
        return CallGuidance(play: play, fromStartingHands: baseline.usesStartingHands)
    }
}
