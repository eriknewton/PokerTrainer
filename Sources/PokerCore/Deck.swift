/// A reproducible SplitMix64 random source for tests and hand replays.
/// This is not cryptographically secure; use SystemRandomNumberGenerator for normal play.
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    /// Starts a deterministic sequence from the supplied seed.
    public init(seed: UInt64) { state = seed }

    /// Returns the next word using the published SplitMix64 mixing constants and shifts.
    public mutating func next() -> UInt64 {
        // Algorithm constants, not poker quantities; wrapping arithmetic is intentional.
        state &+= 0x9E37_79B9_7F4A_7C15
        var word = state
        word = (word ^ (word >> 30)) &* 0xBF58_476D_1CE4_E5B9
        word = (word ^ (word >> 27)) &* 0x94D0_49BB_1331_11EB
        return word ^ (word >> 31)
    }
}

/// A standard deck, dealt from the end of its remaining cards in constant time.
public struct Deck: Sendable {
    /// Remaining cards in storage order; the last card is dealt next.
    public private(set) var cards: [Card]

    /// Creates an unshuffled deck in suit order, then ascending rank order.
    public init() {
        cards = Suit.allCases.flatMap { suit in Rank.allCases.map { Card(rank: $0, suit: suit) } }
    }

    /// The number of cards still available.
    public var count: Int { cards.count }

    /// Randomizes the remaining cards using an injected random source.
    public mutating func shuffle<R: RandomNumberGenerator>(using generator: inout R) {
        cards.shuffle(using: &generator)
    }

    /// Randomizes the remaining cards using the system random source for normal play.
    public mutating func shuffle() {
        var generator = SystemRandomNumberGenerator()
        shuffle(using: &generator)
    }

    /// Removes the next card, or returns nil if the deck is empty.
    public mutating func deal() -> Card? { cards.popLast() }

    /// Deals cards in draw order. Negative counts or overdraws return nil without consuming cards.
    /// Dealing zero cards succeeds with an empty array.
    public mutating func deal(_ count: Int) -> [Card]? {
        guard count >= 0, count <= cards.count else { return nil }
        let result = Array(cards.suffix(count).reversed())
        cards.removeLast(count)
        return result
    }
}
