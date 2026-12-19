import Foundation

extension CoachGrader {
    /// Representative legal sizes, deduplicated when short stacks collapse sizes together.
    public static func options(for spot: CoachSpot) -> [CoachOption] {
        let context = spot.context
        let legal = context.legalActions
        var actions: [PlayerAction] = []
        if legal.canFold && !legal.canCheck { actions.append(.fold) }
        if legal.canCheck { actions.append(.check) }
        if legal.callAmount != nil { actions.append(.call) }
        if let range = legal.betRange {
            for fraction in [CoachThresholds.smallBet, CoachThresholds.mediumBet, CoachThresholds.largeBet] {
                actions.append(.bet(clamp(Double(context.pot) * fraction, range)))
            }
            actions.append(.bet(range.upperBound))
        }
        if let range = legal.raiseRange {
            let highest = context.seats.map(\.streetBet).max() ?? context.bigBlind
            let standard =
                spot.preflopRaiseCount == 0 && context.board.isEmpty
                ? Double(context.bigBlind)
                    * (CoachThresholds.openingMultiple + Double(spot.limperCount) * CoachThresholds.perLimper)
                : Double(highest) * CoachThresholds.reraiseMultiple
            let large =
                Double(context.seats[context.seat].streetBet) + Double(legal.callAmount ?? 0) * 2 + Double(context.pot)
            for amount in [Double(range.lowerBound), standard, large, Double(range.upperBound)] {
                actions.append(.raise(to: clamp(amount, range)))
            }
        }
        var unique: [CoachOption] = []
        for action in actions where legal.contains(action) && !unique.contains(where: { $0.action == action }) {
            unique.append(option(action, context: context))
        }
        return unique
    }

    static func bet(_ spot: CoachSpot, fraction: Double) -> CoachOption? {
        guard let range = spot.context.legalActions.betRange else { return nil }
        return option(.bet(clamp(Double(spot.context.pot) * fraction, range)), context: spot.context)
    }
    static func preferredRaise(_ spot: CoachSpot, _ options: [CoachOption]) -> CoachOption? {
        guard let range = spot.context.legalActions.raiseRange else { return nil }
        let highest = spot.context.seats.map(\.streetBet).max() ?? spot.context.bigBlind
        let target =
            spot.preflopRaiseCount == 0 && spot.context.board.isEmpty
            ? Double(spot.context.bigBlind)
                * (CoachThresholds.openingMultiple + Double(spot.limperCount) * CoachThresholds.perLimper)
            : Double(highest) * CoachThresholds.reraiseMultiple
        return option(.raise(to: clamp(target, range)), context: spot.context)
    }
    /// The pot-sized raise total: the hero's street bet, the call, then the pot after calling.
    static func potRaise(_ spot: CoachSpot) -> Int? {
        let context = spot.context
        guard let range = context.legalActions.raiseRange else { return nil }
        let call = Double(context.legalActions.callAmount ?? 0)
        return clamp(Double(context.seats[context.seat].streetBet) + call * 2 + Double(context.pot), range)
    }
    static func amount(_ action: PlayerAction) -> Int? {
        switch action {
        case .bet(let amount), .raise(let amount): amount
        default: nil
        }
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Int>) -> Int {
        if value.rounded() >= Double(range.upperBound) { return range.upperBound }
        if value.rounded() <= Double(range.lowerBound) { return range.lowerBound }
        return Int(value.rounded())
    }
    static func option(_ action: PlayerAction, context: PolicyContext) -> CoachOption {
        let label: String
        switch action {
        case .fold: label = "Fold"
        case .check: label = "Check"
        case .call: label = "Call \(context.legalActions.callAmount ?? 0)"
        case .bet(let amount):
            var size = ""
            if amount == context.seats[context.seat].stack + context.seats[context.seat].streetBet {
                size = ", all-in"
            } else if let range = context.legalActions.betRange {
                if amount == clamp(Double(context.pot) * CoachThresholds.smallBet, range) {
                    size = ", a third of the pot"
                } else if amount == clamp(Double(context.pot) * CoachThresholds.mediumBet, range) {
                    size = ", two thirds of the pot"
                } else if amount == clamp(Double(context.pot) * CoachThresholds.largeBet, range) {
                    size = ", the pot"
                }
            }
            label = "Bet \(amount)" + size
        case .raise(let amount):
            label =
                "Raise to \(amount)"
                + (amount == context.seats[context.seat].stack + context.seats[context.seat].streetBet
                    ? ", all-in" : "")
        }
        return .init(action: action, label: label)
    }
    static func isWager(_ action: PlayerAction) -> Bool {
        switch action {
        case .bet, .raise: true
        default: false
        }
    }

    static func assumption(_ spot: CoachSpot) -> String {
        spot.assumption.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(
            in: CharacterSet(charactersIn: ".")
        ).lowercasingFirst
    }

}

extension String {
    fileprivate var lowercasingFirst: String { prefix(1).lowercased() + dropFirst() }
}
