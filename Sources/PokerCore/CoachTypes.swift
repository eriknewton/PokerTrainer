import Foundation

/// A public opponent profile at the instant of a decision, without private cards.
public struct CoachOpponent: Sendable, Equatable {
    public let seat: Int
    public let name: String
    public let personality: PlayerPersonality
    public let position: Position
    public init(seat: Int, name: String, personality: PlayerPersonality, position: Position) {
        self.seat = seat
        self.name = name
        self.personality = personality
        self.position = position
    }
}

/// Immutable decision inputs. Chance is sampled once by the caller, never by the grader.
public struct CoachSpot: Sendable {
    public let context: PolicyContext
    public var chanceToWin: Double?
    public var estimatedOpponentCount: Int
    public var assumption: String
    public let opponents: [CoachOpponent]
    public let bettorSeat: Int?
    public let lastAggressorSeat: Int?
    public let firstPreflopRaiser: Int?
    public let preflopRaiseCount: Int
    public let limperCount: Int
    public let closingAction: Bool
    public var opponentHands: EquityOpponent?
    public var facedRaise: Bool
    public var timedOut: Bool
    /// What the pros know about you, so the coach can name the habit a pro is pressing. Nil away from the pros.
    public var read: PlayerRead? = nil
    public init(
        context: PolicyContext, chanceToWin: Double?, estimatedOpponentCount: Int,
        assumption: String, opponents: [CoachOpponent], bettorSeat: Int? = nil,
        lastAggressorSeat: Int? = nil, firstPreflopRaiser: Int? = nil,
        preflopRaiseCount: Int = 0, limperCount: Int = 0, closingAction: Bool = false,
        timedOut: Bool = false, opponentHands: EquityOpponent? = nil, facedRaise: Bool = false
    ) {
        self.context = context
        self.chanceToWin = chanceToWin
        self.estimatedOpponentCount = estimatedOpponentCount
        self.assumption = assumption
        self.opponents = opponents
        self.bettorSeat = bettorSeat
        self.lastAggressorSeat = lastAggressorSeat
        self.firstPreflopRaiser = firstPreflopRaiser
        self.preflopRaiseCount = preflopRaiseCount
        self.limperCount = limperCount
        self.closingAction = closingAction
        self.timedOut = timedOut
        self.opponentHands = opponentHands
        self.facedRaise = facedRaise
    }
    /// The bettor, last aggressor, sole opponent, or next clockwise live opponent, in that order.
    public var relevantOpponent: CoachOpponent? {
        if let bettorSeat, let found = opponents.first(where: { $0.seat == bettorSeat }) { return found }
        if let lastAggressorSeat, let found = opponents.first(where: { $0.seat == lastAggressorSeat }) { return found }
        return opponents.min {
            ($0.seat - context.seat + context.seats.count) % context.seats.count
                < ($1.seat - context.seat + context.seats.count) % context.seats.count
        }
    }
}

/// A concrete legal action, including total street amount for a bet or raise.
public struct CoachOption: Equatable, Sendable {
    public let action: PlayerAction
    public let label: String
}

/// A calm rating of a human decision.
public enum CoachVerdict: String, Sendable, CaseIterable {
    case wellPlayed = "Well played"
    case reasonable = "Reasonable"
    case costly = "Costly"
}

/// One explanation panel and its preferred legal action.
public struct CoachRecommendation: Sendable {
    public let title: String
    public let reason: String
    public let best: CoachOption
}

/// An option row with honest comparison tags.
public struct CoachOptionRow: Sendable {
    public let option: CoachOption
    public let tags: [String]
    public let isPlayedAction: Bool
}

/// Complete baseline-first teaching feedback for a single decision.
public struct CoachGrade: Sendable {
    public let why: [String]
    public let whatWouldChangeIt: String?
    public let rule: CoachRule
    public let repeatsBaseline: Bool
    public let verdict: CoachVerdict
    public let headline: String
    public let strength: String
    public let baseline: CoachRecommendation
    public let opponentName: String
    public let adjustment: CoachRecommendation
    public let options: [CoachOptionRow]
    public let lesson: String
    public let chanceToWin: Double?
    public let assumption: String
    public var solverAdvice: SolverSpotAdvice? = nil
}

/// Authored teaching judgments, not fitted data or claims of solved strategies.
public enum CoachThresholds {
    /// Authored judgment, not fitted data: full-weight chart hands always raise.
    public static let raiseCutoff = 1.0
    /// Authored judgment, not fitted data: within five points of the price either choice is reasonable.
    /// The chance is an estimate built from a model of the bettor's hands, so a narrower band would claim precision it
    /// does not have.
    public static let closeMargin = 0.05
    /// Authored judgment, not fitted data: heads-up value betting starts at 60 percent.
    public static let valueChance = 0.60
    /// Authored judgment, not fitted data: value raising starts at 80 percent.
    public static let raiseChance = 0.80
    /// Authored judgment, not fitted data: medium showdown chance starts at 40 percent.
    public static let mediumChance = 0.40
    /// Authored judgment, not fitted data: add six percentage points per additional opponent.
    public static let extraOpponent = 0.06
    /// Authored judgment, not fitted data: cap multi-opponent value thresholds at 95 percent.
    public static let maximumValueChance = 0.95
    /// Authored judgment, not fitted data: blind calls are cheap at at most 20 percent of the pot after calling.
    public static let cheapPrice = 0.20
    /// Authored judgment, not fitted data: calls-a-lot value bets can be eight points thinner.
    public static let callerValueDiscount = 0.08
    /// Authored judgment, not fitted data: small bets are a third of the pot.
    public static let smallBet = 1.0 / 3.0
    /// Authored judgment, not fitted data: medium bets are two thirds of the pot.
    public static let mediumBet = 2.0 / 3.0
    /// Authored judgment, not fitted data: large bets are one pot.
    public static let largeBet = 1.0
    /// Authored judgment, not fitted data: open to two and a half big blinds.
    public static let openingMultiple = 2.5
    /// Authored judgment, not fitted data: add one big blind per caller before raising.
    public static let perLimper = 1.0
    /// Authored judgment, not fitted data: a standard reraise is three times the previous wager.
    public static let reraiseMultiple = 3.0
    /// Authored judgment, not fitted data: nearby slider sizes within 15 percent of the target are equivalent.
    public static let sizingTolerance = 0.15
    /// Authored judgment, not fitted data: raise sizes within 40 percent of the standard size are equivalent,
    /// because opening to two, two and a half or three big blinds are all ordinary sizes.
    public static let raiseTolerance = 0.40
    /// One chip: on small pots a rounded size one chip away from the target is the same size.
    public static let sizingChipSlack = 1.0
    /// Authored judgment, not fitted data: a thin bet or a bluff stays reasonable up to half the pot.
    public static let thinBetCeiling = 0.5
    /// Authored judgment, not fitted data: kings and aces always continue against repeated raises.
    public static let repeatedRaisePair = Rank.king
    /// Authored judgment, not fitted data: two board cards of one suit make flush draws possible.
    public static let wetSuitCount = 2
    /// Authored judgment, not fitted data: two distinct board ranks in a five-rank window make straight draws possible.
    public static let wetConnectedRanks = 2
}
