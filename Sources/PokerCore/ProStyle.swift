/// How strongly each pro leans on each pressure move. Every value is a chance (0 to 1) that a hand
/// which qualifies for the move gets it, before the read on you scales it up or down. These are
/// authored judgments from the research note (`docs/research/pressure-play-2026-12-02.md`), not
/// fitted data.
public struct ProStyle: Sendable, Equatable {
    /// Extra share of all starting hands opened from the cutoff, button and small blind.
    public let stealExtra: Double
    /// Chance a light-reraise candidate reraises an opening raise (or squeezes).
    public let lightReraise: Double
    /// Chance a 4-bet bluff candidate (small suited aces) reraises a reraise.
    public let fourBetBluff: Double
    /// Chance to bet the flop after raising before the flop: dry boards, then boards with draws.
    public let followUpDry: Double
    public let followUpWet: Double
    /// Chance to bet the turn again with a draw, or when the turn card is a scary one.
    public let barrel: Double
    /// Chance to bluff the river with a hand that has missed.
    public let riverBluff: Double
    /// Chance a turn or river bet is an overbet (more than the pot), for strong hands and bluffs alike.
    public let overbet: Double
    /// Chance to bet when the last street was checked by everyone, or when you check to them.
    public let afterChecks: Double
    /// Chance to check-raise a bet on the flop with a draw or a hand with backdoor chances.
    public let checkRaise: Double
    /// Chance to call a flop bet in position with a weak hand, planning to take the pot later.
    public let float: Double
    /// Chance to check a very strong hand to let you bet (and raise you later).
    public let trap: Double
    /// How far the read on you moves every frequency above (0 ignores it, 1 follows it fully).
    public let adapt: Double
    /// Small bets (a quarter to a third of the pot) after checks and on the flop, instead of half or more.
    public var smallBets = false
    /// Bets medium hands for value whether or not you call too much.
    public var thinValue = false

    public static func of(_ personality: PlayerPersonality) -> ProStyle {
        switch personality {
        case .bully:
            ProStyle(
                stealExtra: 0.16, lightReraise: 0.55, fourBetBluff: 0.45, followUpDry: 0.85, followUpWet: 0.6,
                barrel: 0.45, riverBluff: 0.35, overbet: 0.15, afterChecks: 0.6, checkRaise: 0.15, float: 0.2,
                trap: 0.05, adapt: 0.6)
        case .relentless:
            ProStyle(
                stealExtra: 0.08, lightReraise: 0.3, fourBetBluff: 0.25, followUpDry: 0.85, followUpWet: 0.7,
                barrel: 0.7, riverBluff: 0.55, overbet: 0.45, afterChecks: 0.75, checkRaise: 0.15, float: 0.2,
                trap: 0.05, adapt: 0.6)
        case .trapper:
            ProStyle(
                stealExtra: 0.06, lightReraise: 0.25, fourBetBluff: 0.2, followUpDry: 0.5, followUpWet: 0.4,
                barrel: 0.35, riverBluff: 0.35, overbet: 0.2, afterChecks: 0.55, checkRaise: 0.55, float: 0.55,
                trap: 0.45, adapt: 0.6)
        case .needler:
            {
                var style = ProStyle(
                    stealExtra: 0.08, lightReraise: 0.25, fourBetBluff: 0.2, followUpDry: 0.9, followUpWet: 0.6,
                    barrel: 0.4, riverBluff: 0.3, overbet: 0, afterChecks: 0.9, checkRaise: 0.15, float: 0.4,
                    trap: 0.1, adapt: 0.6)
                style.smallBets = true
                style.thinValue = true
                return style
            }()
        default:
            // The Reader starts from a balanced middle and follows the read on you most closely.
            ProStyle(
                stealExtra: 0.1, lightReraise: 0.35, fourBetBluff: 0.3, followUpDry: 0.75, followUpWet: 0.55,
                barrel: 0.5, riverBluff: 0.4, overbet: 0.25, afterChecks: 0.6, checkRaise: 0.3, float: 0.35,
                trap: 0.2, adapt: 1)
        }
    }
}

/// What a solid regular does, the reference the read on you is compared with (research note,
/// section 3.2). Each is the share of chances on which that player does the thing.
public enum PopulationHabits {
    public static let foldsToReraise = 0.6
    public static let foldsBlindToSteal = 0.5
    public static let foldsToFlopBet = 0.4
    public static let foldsToTurnBet = 0.45
    public static let foldsToRiverBet = 0.5
    public static let foldsToRaise = 0.45
    public static let followsUp = 0.62
    public static let reraises = 0.075
    public static let playsHand = 0.25
    public static let raisesFirst = 0.19
    public static let checkRaises = 0.10
    /// Your rate is blended with the typical one as if it had this many extra chances (research 3.1).
    public static let priorWeight = 20.0
    /// Chances after which a pro fully trusts a rate: before the flop, and after it.
    public static let trustPreflop = 40
    public static let trustPostflop = 60
    /// Fewer chances than this and the Patterns page says there is not enough to judge.
    public static let minimumPreflopChances = 15
    public static let minimumPostflopChances = 15
    /// A rate this far above or below a typical player's (as a share of it) counts as a habit worth
    /// pressing: on the Patterns page and in the coach's note at the table alike.
    public static let leanMargin = 0.2
}
