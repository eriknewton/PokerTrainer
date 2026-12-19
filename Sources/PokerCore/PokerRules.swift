/// Shared sizes and multiplicities for a standard Texas hold 'em game.
public enum PokerRules {
    /// Distinct ranks in a standard deck.
    public static let rankCount = 13
    /// Distinct suits in a standard deck.
    public static let suitCount = 4
    /// Cards in a standard deck, without jokers.
    public static let cardsPerDeck = rankCount * suitCount
    /// Private cards dealt to each hold 'em player.
    public static let holeCards = 2
    /// Community cards before the flop.
    public static let preflopBoardCards = 0
    /// Community cards after the flop.
    public static let flopBoardCards = 3
    /// Community cards after the turn.
    public static let turnBoardCards = 4
    /// Community cards after the river.
    public static let riverBoardCards = 5
    /// Cards used to rank a poker hand.
    public static let cardsPerHand = 5
    /// Largest holding accepted by the evaluator.
    public static let maximumEvaluatedCards = holeCards + riverBoardCards
    /// Cards of the same rank forming a pair.
    public static let pairSize = 2
    /// Cards of the same rank forming three of a kind.
    public static let tripsSize = 3
    /// Cards of the same rank forming four of a kind.
    public static let quadsSize = 4
    /// Number of pairs in two pair.
    public static let twoPairCount = 2
}

// Each rank fits in four bits (the largest rank, ace, is 14).
enum HandEncoding {
    static let bitsPerRank = 4
    static let rankMask: UInt32 = (1 << bitsPerRank) - 1
    static let categoryShift = bitsPerRank * PokerRules.cardsPerHand
    static let wheelHigh = Rank.five.rawValue
    static let wheelMask: UInt16 =
        (1 << (Rank.ace.rawValue - Rank.two.rawValue))
        | ((1 << (PokerRules.cardsPerHand - 1)) - 1)
}
