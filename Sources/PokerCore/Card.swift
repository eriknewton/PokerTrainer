/// A card rank, ordered from two through ace. Ace is low only in a wheel straight.
public enum Rank: Int, CaseIterable, Hashable, Sendable, Comparable, CustomStringConvertible {
    case two = 2
    case three, four, five, six, seven, eight, nine, ten, jack, queen, king, ace

    /// Parses exactly one uppercase rank symbol: 2–9, T, J, Q, K, or A in O(1).
    public init?(_ symbol: String) {
        switch symbol {
        case "2": self = .two
        case "3": self = .three
        case "4": self = .four
        case "5": self = .five
        case "6": self = .six
        case "7": self = .seven
        case "8": self = .eight
        case "9": self = .nine
        case "T": self = .ten
        case "J": self = .jack
        case "Q": self = .queen
        case "K": self = .king
        case "A": self = .ace
        default: return nil
        }
    }

    init?(ascii byte: UInt8) {
        switch byte {
        case UInt8(ascii: "2"): self = .two
        case UInt8(ascii: "3"): self = .three
        case UInt8(ascii: "4"): self = .four
        case UInt8(ascii: "5"): self = .five
        case UInt8(ascii: "6"): self = .six
        case UInt8(ascii: "7"): self = .seven
        case UInt8(ascii: "8"): self = .eight
        case UInt8(ascii: "9"): self = .nine
        case UInt8(ascii: "T"): self = .ten
        case UInt8(ascii: "J"): self = .jack
        case UInt8(ascii: "Q"): self = .queen
        case UInt8(ascii: "K"): self = .king
        case UInt8(ascii: "A"): self = .ace
        default: return nil
        }
    }

    /// The standard single-character rank symbol.
    public var description: String {
        switch self {
        case .two: "2"
        case .three: "3"
        case .four: "4"
        case .five: "5"
        case .six: "6"
        case .seven: "7"
        case .eight: "8"
        case .nine: "9"
        case .ten: "T"
        case .jack: "J"
        case .queen: "Q"
        case .king: "K"
        case .ace: "A"
        }
    }

    /// Compares the ordinary numeric rank, with ace highest.
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var name: String {
        switch self {
        case .two: "two"
        case .three: "three"
        case .four: "four"
        case .five: "five"
        case .six: "six"
        case .seven: "seven"
        case .eight: "eight"
        case .nine: "nine"
        case .ten: "ten"
        case .jack: "jack"
        case .queen: "queen"
        case .king: "king"
        case .ace: "ace"
        }
    }

    var plural: String { self == .six ? "sixes" : name + "s" }
    var bit: UInt16 { 1 << (rawValue - Self.two.rawValue) }
}

/// A suit. Suits have no poker strength and deliberately do not conform to Comparable.
public enum Suit: Int, CaseIterable, Hashable, Sendable, CustomStringConvertible {
    case clubs, diamonds, hearts, spades

    /// Parses one lowercase suit symbol: c, d, h, or s in O(1).
    public init?(_ symbol: String) {
        switch symbol {
        case "c": self = .clubs
        case "d": self = .diamonds
        case "h": self = .hearts
        case "s": self = .spades
        default: return nil
        }
    }

    init?(ascii byte: UInt8) {
        switch byte {
        case UInt8(ascii: "c"): self = .clubs
        case UInt8(ascii: "d"): self = .diamonds
        case UInt8(ascii: "h"): self = .hearts
        case UInt8(ascii: "s"): self = .spades
        default: return nil
        }
    }

    /// The standard single-character suit symbol.
    public var description: String {
        switch self {
        case .clubs: "c"
        case .diamonds: "d"
        case .hearts: "h"
        case .spades: "s"
        }
    }
}

/// An immutable playing card. Card identity includes its suit; hand strength does not.
public struct Card: Hashable, Sendable, CustomStringConvertible {
    /// This card's rank.
    public let rank: Rank
    /// This card's suit.
    public let suit: Suit

    /// Creates a card from its rank and suit.
    public init(rank: Rank, suit: Suit) {
        self.rank = rank
        self.suit = suit
    }

    /// Parses exactly a rank symbol followed by a suit symbol, for example `As` or `Td`.
    public init?(_ shortForm: String) {
        let utf8 = shortForm.utf8
        guard utf8.count == 2 else { return nil }
        let first = utf8[utf8.startIndex]
        let second = utf8[utf8.index(after: utf8.startIndex)]
        guard let rank = Rank(ascii: first), let suit = Suit(ascii: second) else { return nil }
        self.init(rank: rank, suit: suit)
    }

    /// The two-character rank-and-suit notation.
    public var description: String { rank.description + suit.description }

    var identityBit: UInt64 {
        1 << (suit.rawValue * PokerRules.rankCount + rank.rawValue - Rank.two.rawValue)
    }
}
