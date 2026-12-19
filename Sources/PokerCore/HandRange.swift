import Foundation

/// Invalid starting-hand notation or an out-of-bounds frequency.
public enum HandRangeError: Error, Equatable, Sendable {
    case invalidNotation(String)
    case invalidWeight(Double)
    case invalidCards
}

/// One of the 169 suit-independent starting hands, such as AKs, T9o, or 77.
public struct HandClass: Hashable, Sendable, CustomStringConvertible, CaseIterable {
    /// Whether the two ranks match, share a suit, or have different suits.
    public enum Kind: String, Sendable { case pair, suited, offsuit }
    /// Higher of the two ranks.
    public let high: Rank
    /// Lower of the two ranks.
    public let low: Rank
    /// Suit relationship (pairs always have different suits).
    public let kind: Kind

    private init(high: Rank, low: Rank, kind: Kind) {
        self.high = high
        self.low = low
        self.kind = kind
    }

    /// Parses a canonical label; reversed ranks and ambiguous nonpairs are rejected.
    public init?(_ label: String) {
        let symbols = Array(label)
        guard symbols.count == PokerRules.holeCards || symbols.count == PokerRules.holeCards + 1,
            let high = Rank(String(symbols[0])), let low = Rank(String(symbols[1])), high >= low
        else { return nil }
        if high == low {
            guard symbols.count == PokerRules.holeCards else { return nil }
            self.init(high: high, low: low, kind: .pair)
        } else {
            guard symbols.count == PokerRules.holeCards + 1 else { return nil }
            switch symbols.last {
            case "s": self.init(high: high, low: low, kind: .suited)
            case "o": self.init(high: high, low: low, kind: .offsuit)
            default: return nil
            }
        }
    }

    /// Classifies exactly two distinct physical cards.
    public init(cards: [Card]) throws {
        guard cards.count == PokerRules.holeCards, cards[0] != cards[1] else { throw HandRangeError.invalidCards }
        let high = max(cards[0].rank, cards[1].rank)
        let low = min(cards[0].rank, cards[1].rank)
        let kind: Kind
        if high == low {
            kind = .pair
        } else if cards[0].suit == cards[1].suit {
            kind = .suited
        } else {
            kind = .offsuit
        }
        self.init(high: high, low: low, kind: kind)
    }

    /// All classes in descending rank order, pairs before suited and offsuit nonpairs.
    public static let allCases: [HandClass] = Rank.allCases.reversed().flatMap { high in
        Rank.allCases.reversed().filter { $0 <= high }.flatMap { low in
            high == low
                ? [HandClass(high: high, low: low, kind: .pair)]
                : [HandClass(high: high, low: low, kind: .suited), HandClass(high: high, low: low, kind: .offsuit)]
        }
    }

    /// Number of distinct physical holdings: six pairs, four suited, twelve offsuit.
    public var combinationCount: Int {
        switch kind {
        case .pair: PokerRules.suitCount * (PokerRules.suitCount - 1) / PokerRules.holeCards
        case .suited: PokerRules.suitCount
        case .offsuit: PokerRules.suitCount * (PokerRules.suitCount - 1)
        }
    }

    /// Standard label, always using the higher rank first.
    public var description: String {
        let suffix: String
        switch kind {
        case .pair: suffix = ""
        case .suited: suffix = "s"
        case .offsuit: suffix = "o"
        }
        return high.description + low.description + suffix
    }

    var combinations: [[Card]] {
        Suit.allCases.flatMap { first in
            Suit.allCases.compactMap { second in
                let included: Bool
                switch kind {
                case .pair: included = first.rawValue < second.rawValue
                case .suited: included = first == second
                case .offsuit: included = first != second
                }
                return included ? [Card(rank: high, suit: first), Card(rank: low, suit: second)] : nil
            }
        }
    }
}

/// A concrete two-card holding and its unnormalized inclusion frequency.
public struct WeightedCombination: Equatable, Sendable {
    /// Exactly two distinct cards.
    public let cards: [Card]
    /// Frequency inherited from the starting-hand class, greater than zero and at most one.
    public let weight: Double
    /// Creates a weighted holding; consuming calculators and codecs validate cards and weight.
    public init(cards: [Card], weight: Double) {
        self.cards = cards
        self.weight = weight
    }
    var mask: UInt64 { cards[0].identityBit | cards[1].identityBit }
}

/// Authored frequencies for every starting-hand class; omitted classes have zero weight.
public struct HandRange: Equatable, Sendable, CustomStringConvertible {
    private var weights: [HandClass: Double]
    private static let concrete = HandClass.allCases.map { ($0, $0.combinations) }
    /// Number of distinct two-card holdings in a full deck (1,326).
    public static let totalCombinations = PokerRules.cardsPerDeck * (PokerRules.cardsPerDeck - 1) / PokerRules.holeCards

    /// Creates an empty range.
    public init() { weights = [:] }

    /// Parses comma-separated classes, pair/nonpair + ladders, and intervals (A5s-A2s).
    /// A nonpair + keeps its high rank fixed (K9s+ ends at KQs). Bare AK means AKs and AKo.
    /// An optional :frequency suffix accepts 0...1, e.g. AKs:0.5. Overlaps use the last entry.
    /// Printing expands ladders to canonical individual labels without losing frequencies.
    public init(_ notation: String) throws {
        self.init()
        if notation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        for raw in notation.split(separator: ",", omittingEmptySubsequences: false) {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = token.split(separator: ":", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count) else { throw HandRangeError.invalidNotation(token) }
            let weight: Double
            if parts.count == 2 {
                guard let parsed = Double(parts[1]) else { throw HandRangeError.invalidNotation(token) }
                weight = parsed
            } else {
                weight = 1
            }
            for hand in try Self.parseClasses(String(parts[0])) { try setWeight(weight, for: hand) }
        }
    }

    /// Returns the inclusion frequency, including zero for absent classes.
    public subscript(hand: HandClass) -> Double { weights[hand, default: 0] }

    /// Sets a finite frequency in 0...1; zero removes the class.
    public mutating func setWeight(_ weight: Double, for hand: HandClass) throws {
        guard weight.isFinite, (0...1).contains(weight) else { throw HandRangeError.invalidWeight(weight) }
        weights[hand] = weight == 0 ? nil : weight
    }

    /// Weighted percentage of all 1,326 hands, before any known-card exclusions.
    public var percentage: Double {
        let percentScale = 100.0
        return weights.reduce(0) { $0 + Double($1.key.combinationCount) * $1.value } / Double(Self.totalCombinations)
            * percentScale
    }

    /// Expands positive weights to physical holdings, removing any that contain a known card.
    public func combinations(excluding knownCards: [Card] = []) -> [WeightedCombination] {
        let known = knownCards.reduce(UInt64(0)) { $0 | $1.identityBit }
        return Self.concrete.flatMap { hand, combinations -> [WeightedCombination] in
            let weight = self[hand]
            guard weight > 0 else { return [] }
            return combinations.compactMap { cards in
                let combo = WeightedCombination(cards: cards, weight: weight)
                return combo.mask & known == 0 ? combo : nil
            }
        }
    }

    /// Canonical, deterministic notation that round-trips every stored frequency.
    public var description: String {
        HandClass.allCases.compactMap { hand -> String? in
            let weight = self[hand]
            guard weight != 0 else { return nil }
            let suffix = weight == 1 ? "" : ":\(weight)"
            return hand.description + suffix
        }.joined(separator: ", ")
    }

    /// All starting hands at full frequency.
    public static let all: HandRange = {
        var range = HandRange()
        for hand in HandClass.allCases { range.weights[hand] = 1 }
        return range
    }()

    private static func parseClasses(_ text: String) throws -> [HandClass] {
        if let hand = HandClass(text) { return [hand] }
        if text.hasSuffix("+"), let start = HandClass(String(text.dropLast())) {
            return HandClass.allCases.filter {
                $0.kind == start.kind
                    && (start.kind == .pair ? $0.high >= start.high : $0.high == start.high && $0.low >= start.low)
            }
        }
        let ends = text.split(separator: "-", omittingEmptySubsequences: false)
        if ends.count == 2, let first = HandClass(String(ends[0])), let last = HandClass(String(ends[1])),
            first.kind == last.kind
        {
            if first.kind == .pair {
                return HandClass.allCases.filter {
                    $0.kind == .pair && (min(first.high, last.high)...max(first.high, last.high)).contains($0.high)
                }
            }
            if first.high == last.high {
                return HandClass.allCases.filter {
                    $0.kind == first.kind && $0.high == first.high
                        && (min(first.low, last.low)...max(first.low, last.low)).contains($0.low)
                }
            }
        }
        if text.count == PokerRules.holeCards, let suited = HandClass(text + "s"), let offsuit = HandClass(text + "o") {
            return [suited, offsuit]
        }
        throw HandRangeError.invalidNotation(text)
    }
}
