/// One blind level of a tournament.
public struct BlindLevel: Equatable, Sendable, Codable {
    public let small: Int
    public let big: Int
    public let ante: Int
    public init(small: Int, big: Int, ante: Int = 0) {
        self.small = small
        self.big = big
        self.ante = ante
    }
}

/// The single-table tournament the trainer plays: six players, rising blinds, two places paid.
/// Authored to match a common online "sit and go", not fitted to anything.
public enum TournamentRules {
    /// Chips each player starts with: 75 big blinds at the first level (1,500 / 20).
    public static let startingChips = 1_500
    /// Hands played at each level before the blinds rise.
    public static let handsPerLevel = 10
    /// The blind schedule; after the last level the blinds stay where they are. No antes.
    public static let levels: [BlindLevel] = [
        .init(small: 10, big: 20), .init(small: 15, big: 30), .init(small: 25, big: 50), .init(small: 50, big: 100),
        .init(small: 75, big: 150), .init(small: 100, big: 200), .init(small: 150, big: 300),
        .init(small: 200, big: 400), .init(small: 300, big: 600), .init(small: 400, big: 800),
        .init(small: 600, big: 1_200), .init(small: 800, big: 1_600), .init(small: 1_000, big: 2_000),
    ]
    /// Each paid place's share of the prize, first place first. The count is the number of places paid.
    public static let payouts: [Double] = [0.65, 0.35]
    public static var placesPaid: Int { payouts.count }

    /// The level index (0 is the first) for a hand number counted from 1.
    public static func levelIndex(forHand hand: Int) -> Int {
        min(levels.count - 1, max(0, hand - 1) / handsPerLevel)
    }
    public static func level(forHand hand: Int) -> BlindLevel { levels[levelIndex(forHand: hand)] }
    /// Hands still to play at the current level after `hand`, or nil once the blinds stop rising.
    public static func handsUntilNextLevel(afterHand hand: Int) -> Int? {
        let clamped = max(0, hand)
        let index = levelIndex(forHand: max(1, clamped))
        guard index < levels.count - 1 else { return nil }
        return (index + 1) * handsPerLevel - clamped
    }
    /// The share of the prize for a finishing place counted from 1, or nil when it is not paid.
    public static func payout(forPlace place: Int) -> Double? {
        payouts.indices.contains(place - 1) ? payouts[place - 1] : nil
    }
    /// True on the bubble: one more player out and everyone left is paid.
    public static func isBubble(playersLeft: Int) -> Bool { playersLeft == placesPaid + 1 }
}
