/// What a pro chose to show you after you folded to it.
public enum ShownHand: String, Codable, Sendable, Equatable {
    /// A hand that had little or nothing: they want you calling more from now on.
    case bluff
    /// A very strong hand: they want you folding more from now on.
    case strong
}

/// Showing cards on purpose (research note, T18 "image play"). Only the pros do it, only after you
/// folded to them, and never with a medium hand, which would teach you nothing they want you to learn.
extension RuleBasedPolicy {
    /// Whether this pro shows its cards after winning a pot you folded, and what kind of hand it was.
    public func showsCards<Generator: RandomNumberGenerator>(
        hole: [Card], board: [Card], using generator: inout Generator
    ) -> ShownHand? {
        guard personality.isPro, let kind = Self.showable(hole: hole, board: board) else { return nil }
        let chances = ImageTuning.showChances(personality)
        var chance = kind == .bluff ? chances.bluff : chances.strong
        // A player whose calling does not change after seeing bluffs is not worth showing them to
        // (research note, P27 stop rule); they still show one now and then so the habit stays visible.
        if kind == .bluff, read?.respondsToShownBluffs == false { chance *= ImageTuning.ignoredShowShare }
        return Double.random(in: 0..<1, using: &generator) < chance ? kind : nil
    }

    /// Whether a hand is worth showing and as what: weak hands are bluffs, very strong hands are strong,
    /// and everything in between is never shown.
    static func showable(hole: [Card], board: [Card]) -> ShownHand? {
        if board.isEmpty {
            guard let hand = try? HandClass(cards: hole) else { return nil }
            let percentile = startingPercentiles[hand, default: 1]
            if percentile >= ImageTuning.preflopBluffPercentile { return .bluff }
            if percentile < ImageTuning.preflopStrongPercentile { return .strong }
            return nil
        }
        guard let value = try? HandEvaluator.evaluate(hole + board) else { return nil }
        let holeRanks = Set(hole.map(\.rank))
        switch value.category {
        case .highCard:
            return .bluff
        case .onePair:
            // A pair that is all on the board is no hand of their own.
            return value.tieBreakRanks.first.map { holeRanks.contains($0) } == false ? .bluff : nil
        case .twoPair:
            let pairs = value.tieBreakRanks.prefix(2)
            return pairs.allSatisfy(holeRanks.contains) ? .strong : nil
        default:
            return .strong
        }
    }

    /// How much this pro bluffs, after what it showed you: half as often once it has shown a bluff
    /// (you will call more), a little more often once it has shown a strong hand (you will fold more).
    var imageBluffFactor: Double {
        switch image {
        case .bluff: ImageTuning.bluffsAfterShownBluff
        case .strong: ImageTuning.bluffsAfterShownStrength
        case nil: 1
        }
    }

    /// Value bets get bigger after a shown bluff, because you are expected to call more.
    var imageValueFactor: Double { image == .bluff ? ImageTuning.valueAfterShownBluff : 1 }
}

/// Image play numbers, from the research note's T18 parameters; judgments, not fitted data.
public enum ImageTuning {
    /// Hands for which a shown hand changes how the pro plays you (T18 "window").
    public static let window = 30
    /// The research note's T18 window: value sizes up a quarter, bluffs halved.
    static let valueAfterShownBluff = 1.25
    static let bluffsAfterShownBluff = 0.5
    static let bluffsAfterShownStrength = 1.25
    /// A starting hand outside the best 55% is a bluff when shown; inside the best 5% it is strong.
    static let preflopBluffPercentile = 0.55
    static let preflopStrongPercentile = 0.05
    /// Once you are known not to react to shown bluffs, a pro shows one this share as often.
    static let ignoredShowShare = 0.25
    /// The P27 stop rule: shown bluffs, and river bets faced after them, before judging the reaction,
    /// and the drop in river folds that counts as reacting.
    public static let minimumShownBluffs = 5
    public static let minimumRiverChancesAfterShow = 15
    public static let reactionDrop = 0.05

    /// The chance each pro shows a bluff, and a strong hand, after you fold to it. The research note
    /// gives 30% to 50% for bluffs; the loud styles sit at the top, the Trapper rarely shows anything.
    static func showChances(_ personality: PlayerPersonality) -> (bluff: Double, strong: Double) {
        switch personality {
        case .bully: (0.5, 0.2)
        case .relentless: (0.45, 0.15)
        case .needler: (0.35, 0.1)
        case .reader: (0.4, 0.15)
        case .trapper: (0.15, 0.3)
        default: (0, 0)
        }
    }
}
