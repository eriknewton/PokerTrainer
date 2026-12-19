// Additive serialization support for typed hand histories; existing card APIs are unchanged.
extension Rank: Codable {}
extension Suit: Codable {}
extension Card: Codable {
    private enum CodingKeys: String, CodingKey { case rank, suit }

    /// Reads a valid rank and suit; invalid enum values fail decoding.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            rank: try container.decode(Rank.self, forKey: .rank),
            suit: try container.decode(Suit.self, forKey: .suit))
    }

    /// Writes this card's rank and suit.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rank, forKey: .rank)
        try container.encode(suit, forKey: .suit)
    }
}
