import Foundation
import PokerCore

/// The coach's view of a play before you make it: how each nearby choice would be graded, the rule
/// of thumb behind the first one, and the full coach sheet for it.
public struct CoachPreview: Sendable {
    public struct Line: Sendable, Identifiable {
        public let action: PlayerAction
        public let label: String
        public let verdict: CoachVerdict
        public var id: String { label }
    }
    /// The play you are about to make first, then the alternatives.
    public let lines: [Line]
    /// The rule of thumb behind the first line's grade.
    public let rule: CoachRule
    /// The coach sheet for the first line, exactly as it would read after playing it.
    public let detail: StoredDecision
}

extension GameSession {
    /// Facts worth noticing at this decision; empty when the coach is off or it is not your turn.
    public var coachNotes: [String] {
        guard coachVisible, isHumanTurn, let spot = decisionSpot else { return [] }
        return CoachNotes.make(spot: spot)
    }

    /// The what-if panel for decisions the call readout does not cover: the first decision before the
    /// flop when nobody has raised, and every spot where nobody has bet. `amount` is the bet size the
    /// player has selected; nil means the table's default size.
    public func preview(wager amount: Int?) -> CoachPreview? {
        guard coachVisible, isHumanTurn, let legal = humanLegalActions, let spot = decisionSpot else {
            return nil
        }
        var actions: [PlayerAction] = []
        if legal.callAmount != nil {
            // A raised pot or any bet after the flop gets the call readout instead.
            guard spot.context.board.isEmpty, spot.preflopRaiseCount == 0 else { return nil }
            if let raise = CoachGrader.standardRaise(spot: spot) { actions.append(raise) }
            actions += [.call, .fold]
        } else {
            if legal.betRange != nil {
                let size = amount ?? betChoices.dropFirst().first?.amount ?? legal.betRange!.lowerBound
                if let bet = wagerAction(amount: size) { actions.append(bet) }
            } else if let raise = CoachGrader.standardRaise(spot: spot) {
                actions.append(raise)
            }
            actions.append(.check)
        }
        let graded = actions.compactMap { action in previewGrade(action).map { (action, $0) } }
        guard let first = graded.first, first.0 == actions.first else { return nil }
        return CoachPreview(
            // Shown passive first, as the buttons are laid out (Fold, Call, Raise; Check, Bet). The rule and
            // the detail stay the aggressive play's, the one the coach is asking about.
            lines: graded.reversed().map {
                .init(action: $0.0, label: Self.label($0.0, legal: legal), verdict: $0.1.verdict)
            },
            rule: first.1.rule, detail: detail(first.1, spot: spot))
    }

    /// The coach sheet for calling the bet now faced, opened from the call readout's "Why?" link.
    public var callDetail: StoredDecision? {
        guard coachVisible, isHumanTurn, let spot = decisionSpot, let grade = previewGrade(.call) else {
            return nil
        }
        return detail(grade, spot: spot)
    }

    /// The verdict a play would get now, or nil while the coach cannot judge it yet.
    public func previewVerdict(_ action: PlayerAction) -> CoachVerdict? { previewGrade(action)?.verdict }

    /// Grades are cached per decision and chance estimate: the table redraws every timer tick.
    func previewGrade(_ action: PlayerAction) -> CoachGrade? {
        guard let spot = decisionSpot else { return nil }
        let key = "\(decisionID)|\(spot.chanceToWin ?? -1)|\(action)"
        if let cached = previewCache[key] { return cached }
        guard let grade = CoachGrader.preview(spot: spot, played: action) else { return nil }
        previewCache[key] = grade
        return grade
    }

    private func detail(_ grade: CoachGrade, spot: CoachSpot) -> StoredDecision {
        StoredDecision(
            DecisionReview(id: decisionID, spot: spot, grade: grade, context: reviewContext(spot, now: true)))
    }

    nonisolated static func label(_ action: PlayerAction, legal: LegalActions) -> String {
        switch action {
        case .fold: "Fold"
        case .check: "Check"
        case .call: "Call \(legal.callAmount ?? 0)"
        case .bet(let amount): "Bet \(amount)"
        case .raise(let amount): "Raise to \(amount)"
        }
    }
}
