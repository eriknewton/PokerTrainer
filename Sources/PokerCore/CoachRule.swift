/// The practice area a memorable coaching rule belongs to.
public enum CoachHabit: String, Codable, Sendable, CaseIterable {
    case startingHands, bettingForValue, priceToCall, foldingWhenBeaten, position
    public var title: String {
        switch self {
        case .startingHands: "Starting hands"
        case .bettingForValue: "Betting for value"
        case .priceToCall: "Price to call"
        case .foldingWhenBeaten: "Folding when beaten"
        case .position: "Position"
        }
    }
}

/// Stable teaching rules shared by live coaching, saved hands, and the learning library.
public enum CoachRule: String, Codable, Sendable, CaseIterable, Identifiable {
    case earlySeatStrongHands, kickerTrouble, raiseOrFold, positionIsPower, callingARaise, premiumsRaiseAgain,
        blindDiscount
    case halfPotQuarter, twoAndFour, believeQuietBettors, onePairVersusRaise, payOffBluffers
    case betWhenWorseCalls, wetBigDrySmall, neverBluffACaller, oneOpponentToBluff, bigAgainstCallers
    /// Tournaments only: a short stack first in goes all in or folds.
    case allInOrFold
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .earlySeatStrongHands: "Early seat, strong hands. Late seat, more hands."
        case .kickerTrouble: "A big card with a small partner is a trouble hand."
        case .raiseOrFold: "First in: raise or fold. Do not just call."
        case .positionIsPower: "Acting last is an advantage. Use it."
        case .callingARaise: "A hand good enough to raise may not be good enough to call."
        case .premiumsRaiseAgain: "Aces, kings, queens, ace king: raise again."
        case .blindDiscount: "In the blinds you get a discount: call with more hands."
        case .halfPotQuarter: "Half-pot bet: you need 25%. Pot-size bet: 33%."
        case .twoAndFour: "Cards that help × 2 per card to come. × 4 only when all-in."
        case .believeQuietBettors: "A big bet from a quiet player is a strong hand."
        case .onePairVersusRaise: "One pair is rarely good against a raise on the turn or river."
        case .payOffBluffers: "Against a player who bluffs often, call with good pairs."
        case .betWhenWorseCalls: "Bet when worse hands can call. Check when only better hands call."
        case .wetBigDrySmall: "Draws on the board: bet bigger. No draws: bet smaller."
        case .neverBluffACaller: "Never bluff a player who does not fold."
        case .oneOpponentToBluff: "Bluff one player, not three."
        case .bigAgainstCallers: "Against a player who calls too much, bet your good hands bigger."
        case .allInOrFold:
            "Tournament, \(CoachGrader.bigBlindsText(ShortStackChart.allInOrFoldBigBlinds)) or fewer: all in or fold."
        }
    }
    public var detail: String {
        switch self {
        case .earlySeatStrongHands:
            "More players behind you means more chances someone holds a stronger hand. Choose hands that can stand that pressure."
        case .kickerTrouble:
            "When both players pair the same high card, the second card often decides who wins. A small partner can make an expensive second-best pair."
        case .raiseOrFold:
            "Raising can win the blinds immediately and charges weaker hands to continue. Just calling gives the players behind a cheap way in."
        case .positionIsPower:
            "Acting last lets you see what the other players do before spending chips. That information makes more starting hands worth playing."
        case .callingARaise:
            "A raise has already shown strength, and calling cannot win the pot immediately. Choose hands that hold up against the raiser's likely cards."
        case .premiumsRaiseAgain:
            "The strongest starting hands can get paid by weaker hands. Raising again also makes extra players pay more to join."
        case .blindDiscount:
            "Your blind is already in the pot, so calling a raise costs you less than it costs anyone else. More hands are worth the price, but let them go after the flop when you miss."
        case .halfPotQuarter:
            "Divide the chips to call by the pot after your call. Your chance to win must cover that price under the stated assumptions."
        case .twoAndFour:
            "Count unseen cards that complete your draw and double that count for the next card. With two cards left, multiply by four only if no further bet can keep you from seeing both."
        case .believeQuietBettors:
            "A player who rarely bets usually has something strong when they do. A modest pair needs a low enough price to continue."
        case .onePairVersusRaise:
            "Late raises often come from hands stronger than a single pair. Compare the price with the hands this player would raise."
        case .payOffBluffers:
            "Frequent bluffers can bet hands your pair beats. Let the price and their likely hands guide the call."
        case .betWhenWorseCalls:
            "A good bet gets paid by weaker hands. Checking can keep a medium hand from building a pot against stronger ones."
        case .wetBigDrySmall:
            "Charge drawing hands for the next card. With no draws possible, a smaller bet can keep weaker hands interested."
        case .neverBluffACaller: "A bluff needs a fold to work. Save those chips for a hand this player can pay off."
        case .oneOpponentToBluff:
            "Every extra player is another person who must fold. A bluff is easier to win against one opponent."
        case .bigAgainstCallers:
            "Players who call too often can pay larger bets with weaker hands. Make the most of your strong hands."
        case .allInOrFold:
            "A small raise puts in so much of a short stack that you cannot fold afterwards, and a call lets the players behind in cheaply. Going all in wins the blinds often and makes others risk their tournament to call."
        }
    }
    public var habit: CoachHabit {
        switch self {
        case .earlySeatStrongHands, .kickerTrouble, .raiseOrFold, .callingARaise, .premiumsRaiseAgain, .blindDiscount,
            .allInOrFold:
            .startingHands
        case .positionIsPower: .position
        case .halfPotQuarter, .twoAndFour: .priceToCall
        case .believeQuietBettors, .onePairVersusRaise, .payOffBluffers: .foldingWhenBeaten
        default: .bettingForValue
        }
    }
}

/// Shared, deliberately bounded wording for estimates based on an opponent model.
public enum ChanceWording {
    public static let lowerBound = 0.05
    public static let upperBound = 0.95
    public static let percentScale = 100.0
    public static func percent(_ value: Double) -> String { "\(Int((value * percentScale).rounded()))%" }
    public static func chance(_ value: Double) -> String {
        if value < lowerBound { return "under \(percent(lowerBound))" }
        if value > upperBound { return "over \(percent(upperBound))" }
        return percent(value)
    }
    public static func estimate(_ value: Double) -> String {
        value < lowerBound || value > upperBound ? chance(value) : "about " + chance(value)
    }
}
