/// Behavioral character, independent of the accuracy/skill setting.
public enum PlayerPersonality: String, CaseIterable, Sendable {
    case callsALot = "Calls a lot"
    case cautious = "Cautious"
    case aggressive = "Aggressive"
    case wild = "Wild"
    case solid = "Solid"
    // The pros: a sound base plus pressure moves, adjusted to what they have learned about you.
    case bully = "Bully"
    case relentless = "Relentless"
    case trapper = "Trapper"
    case reader = "Reader"
    case needler = "Needler"

    /// The pros, in the order Setup lists them.
    public static let pros: [PlayerPersonality] = [.bully, .relentless, .trapper, .needler, .reader]
    public var isPro: Bool { Self.pros.contains(self) }

    /// Short description suitable for the table setup screen.
    public var description: String {
        switch self {
        case .callsALot: "Plays too many hands, usually calls, and hates folding."
        case .cautious: "Waits for good cards and gives up readily under pressure."
        case .aggressive: "Chooses hands carefully, then bets and raises often, including bluffs."
        case .wild: "Plays almost anything and makes large, frequent bets."
        case .solid: "Uses standard starting ranges, pot odds, equity estimates, and position."
        case .bully: "Opens, reraises and steals far more than standard play, so you face a raise in most hands."
        case .relentless: "Keeps betting street after street, turns scary cards into big bets, and bluffs rivers."
        case .trapper: "Checks strong hands to raise later, calls to take the pot away later, and check-raises."
        case .reader: "Studies your habits from every hand you have played and attacks whatever you do too often."
        case .needler: "Never gives up a pot: small bets whenever you check, and thin value bets because you call."
        }
    }

    /// What a pro is doing to you, finishing a sentence that starts with their name.
    public var proHabit: String {
        switch self {
        case .bully: "raises and reraises far more often than standard play, with strong hands and weak ones alike"
        case .relentless: "keeps betting, often with draws or nothing, and makes big bets when a scary card comes"
        case .trapper: "slow-plays strong hands and check-raises; a sudden raise from this player is usually strong"
        case .reader: "is adjusting to your habits, betting more where you fold too much and less where you call"
        case .needler: "bets small every time you check and bets medium hands for value because you call"
        default: "plays a sound, standard game"
        }
    }

    /// One-line adjustment the coach can show without poker jargon.
    public var counterTip: String {
        switch self {
        case .callsALot: "Bluff less and bet your good hands for more."
        case .cautious: "Take small pots when they hesitate; respect their big bets."
        case .aggressive: "Let them bet into your strong hands and avoid folding every modest hand."
        case .wild: "Wait for a good hand, then let their oversized bets pay you."
        case .solid: "Respect position, choose good starting hands, and compare the call price with your chances."
        case .bully: "Fight back with your good hands: reraise them, and call more raises in position."
        case .relentless: "Pick hands that can stand three bets and call them down; give up early with weak ones."
        case .trapper: "Be careful when they check twice and then wake up; bet your strong hands, don't slow down."
        case .reader: "Look at what you do too often on the Patterns page; the Reader already has."
        case .needler: "Call small bets more with any pair or draw, and stop paying off its later bets with weak pairs."
        }
    }

    /// Shared-engine parameters. These values are authored behavioral judgments, not fitted data.
    /// The two quiet players' raise thresholds were chosen by measurement (2026-11-14): at 0.86 a
    /// calls-a-lot raise is top pair or better 95% of the time and still happens about once in 35
    /// hands at a low-stakes table; at 0.94 it was stronger but too rare to learn from, and a
    /// cautious player never raised after the flop in 3,000 hands.
    public var parameters: PersonalityParameters {
        switch self {
        case .callsALot:
            .init(
                playedFraction: 0.80, raiseFrequency: 0.75, betFrequency: 0.18,
                bluffFrequency: 0.01, foldMargin: -0.48, valueThreshold: 0.58, betSize: 0.40,
                usesStandardRanges: false, preflopRaiseShare: 0.05, facingBetRaiseThreshold: 0.86,
                facingBetRaiseFrequency: 0.70, protectsRaiseStrength: true)
        case .cautious:
            .init(
                playedFraction: 0.12, raiseFrequency: 0.85, betFrequency: 0.50,
                bluffFrequency: 0, foldMargin: 0.24, valueThreshold: 0.76, betSize: 0.45,
                usesStandardRanges: false, preflopRaiseShare: 0.06, facingBetRaiseThreshold: 0.88,
                facingBetRaiseFrequency: 0.75, protectsRaiseStrength: true)
        case .aggressive:
            .init(
                playedFraction: 0.28, raiseFrequency: 0.85, betFrequency: 0.90,
                bluffFrequency: 0.24, foldMargin: -0.02, valueThreshold: 0.48, betSize: 0.75,
                usesStandardRanges: false, preflopRaiseShare: 1, facingBetRaiseThreshold: 0.48,
                facingBetRaiseFrequency: 0.90, protectsRaiseStrength: false)
        case .wild:
            .init(
                playedFraction: 0.88, raiseFrequency: 0.90, betFrequency: 0.95,
                bluffFrequency: 0.40, foldMargin: -0.25, valueThreshold: 0.35, betSize: 1.15,
                usesStandardRanges: false, preflopRaiseShare: 1, facingBetRaiseThreshold: 0.35,
                facingBetRaiseFrequency: 0.95, protectsRaiseStrength: false)
        case .solid, .bully, .relentless, .trapper, .reader, .needler:
            // The pros fall back on the same sound base when no pressure move applies.
            .init(
                playedFraction: 0.25, raiseFrequency: 0.95, betFrequency: 0.90,
                bluffFrequency: 0.025, foldMargin: 0.035, valueThreshold: 0.53, betSize: 0.65,
                usesStandardRanges: true, preflopRaiseShare: 1, facingBetRaiseThreshold: 0.53,
                facingBetRaiseFrequency: 0.90, protectsRaiseStrength: false)
        }
    }
}

/// Named tuning values consumed by the single rule-based decision engine.
public struct PersonalityParameters: Equatable, Sendable {
    /// Approximate fraction of ranked starting hands considered playable outside standard charts.
    public let playedFraction: Double
    /// Chance to raise a playable starting hand inside preflopRaiseShare.
    public let raiseFrequency: Double
    /// Chance to bet a value hand when checked to.
    public let betFrequency: Double
    /// Chance to bluff when no value bet is available, reduced in multiway pots.
    public let bluffFrequency: Double
    /// Added equity required above pot odds; negative values deliberately overcall.
    public let foldMargin: Double
    /// Estimated pot share required to make a value bet.
    public let valueThreshold: Double
    /// Preferred fraction of the pot to bet after the flop.
    public let betSize: Double
    /// Whether to use the standard position and defense charts before the flop.
    public let usesStandardRanges: Bool
    /// Top share of ranked starting combinations eligible to raise, without mistake error.
    public let preflopRaiseShare: Double
    /// Estimated pot share required to raise an opposing bet.
    public let facingBetRaiseThreshold: Double
    /// Chance to raise when the facing-bet strength requirement is met.
    public let facingBetRaiseFrequency: Double
    /// Quiet players cannot bluff-raise or turn a judgment mistake into a value raise.
    public let protectsRaiseStrength: Bool
}

/// Decision accuracy and sizing discipline; does not replace a player's personality.
public enum PlayerSkill: String, CaseIterable, Sendable {
    case beginner, regular, strong
    // Judgment calls: stronger levels make fewer/smaller errors and use more equity samples.
    var mistakeRate: Double {
        switch self {
        case .beginner: 0.28
        case .regular: 0.10
        case .strong: 0.015
        }
    }
    var sizingNoise: Double {
        switch self {
        case .beginner: 0.60
        case .regular: 0.25
        case .strong: 0.06
        }
    }
    var samples: Int {
        switch self {
        case .beginner: 16
        case .regular: 32
        case .strong: 64
        }
    }
}
