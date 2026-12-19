/// Pure explanation assembly, separate from every grading threshold and verdict.
public enum CoachExplanation {
    struct Text {
        var why: [String]
        var change: String? = nil
        var rule: CoachRule
    }
    static let nextCardMultiplier = 2
    private static let half = 0.5

    static func make(_ spot: CoachSpot, played: PlayerAction, best: PlayerAction, adjusted: PlayerAction) -> Text {
        if spot.context.board.isEmpty { return preflop(spot, played: played, best: best) }
        if spot.context.legalActions.callAmount != nil { return facingBet(spot, played: played) }
        return checkedTo(spot, played: played, best: best, adjusted: adjusted)
    }

    static func name(_ hand: HandClass) -> String {
        if hand.kind == .pair { return "a pair of \(plural(hand.high))" }
        return
            "\(HandWording.rankName(hand.high)) \(HandWording.rankName(hand.low)) \(hand.kind == .suited ? "suited" : "offsuit")"
    }
    static func plural(_ rank: Rank) -> String { rank == .six ? "sixes" : HandWording.rankName(rank) + "s" }
    static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    static func isWager(_ action: PlayerAction) -> Bool {
        switch action {
        case .bet, .raise: true
        default: false
        }
    }
    static func amount(_ action: PlayerAction) -> Int? {
        switch action {
        case .bet(let chips), .raise(let chips): chips
        default: nil
        }
    }
}
