import Foundation

/// Immediate call arithmetic using only chips the player can win.
public struct CoachCallFacts: Sendable {
    public let call: Int
    public let potBeforeCall: Int
    public var potAfterCall: Int { potBeforeCall + call }
    public var price: Double { Double(call) / Double(max(1, potAfterCall)) }
    public let averageChips: Double?
    public let largestPayingBet: Int?

    public init(spot: CoachSpot) {
        let context = spot.context
        call = context.legalActions.callAmount ?? 0
        potBeforeCall = context.potAvailableToCall
        if let chance = spot.chanceToWin {
            averageChips = chance * Double(potBeforeCall) - (1 - chance) * Double(call)
        } else {
            averageChips = nil
        }
        // A changed bet has this simple boundary only in an ordinary heads-up bet.
        // Raises, short calls, and side pots need a different counterfactual.
        if let chance = spot.chanceToWin, chance < Self.half, call > 0,
            spot.opponents.count == 1, !spot.facedRaise,
            context.seats[context.seat].streetBet == 0,
            let opponent = spot.relevantOpponent,
            context.seats[opponent.seat].streetBet == call,
            context.pot == potBeforeCall
        {
            let boundary = chance * Double(potBeforeCall - call) / (1 - Self.two * chance)
            largestPayingBet = boundary >= 1 && boundary < Double(Int.max) ? Int(boundary.rounded(.down)) : nil
        } else {
            largestPayingBet = nil
        }
    }
    private static let half = 0.5
    private static let two = 2.0
}
