/// Shared plain-English hand descriptions for coaching and learning drills.
public enum HandWording {
    /// Describes the player's made hand, distinguishing a shared board pair from their own pair.
    public static func strength(hero: [Card], board: [Card]) -> String {
        let holding: String
        if let value = try? HandEvaluator.evaluate(hero + board) {
            if value.category == .onePair, let top = board.map(\.rank).max(), hero.contains(where: { $0.rank == top }),
                value.tieBreakRanks.first == top
            {
                holding = "top pair, a pair of \(plural(top)) with the highest card on the board"
            } else {
                let ranks = value.tieBreakRanks
                let first = rankName(ranks[0])
                let plural = plural(ranks[0])
                let single = article(ranks[0]) + " " + first
                switch value.category {
                // A pair or high card that sits entirely on the board is not the hero's own hand.
                case .highCard:
                    holding = hero.contains(where: { $0.rank == ranks[0] }) ? "\(first) high, with no pair" : "no pair"
                case .onePair:
                    holding =
                        hero.contains(where: { $0.rank == ranks[0] })
                        ? "a pair of \(plural)"
                        : "no pair of your own; the pair of \(plural) on the board belongs to everyone"
                case .twoPair: holding = "two pair, \(plural) and \(Self.plural(ranks[1]))"
                case .threeOfAKind: holding = "three \(plural)"
                case .fourOfAKind: holding = "four \(plural)"
                case .straight: holding = "a straight, five cards in order up to \(single)"
                case .flush: holding = "a flush, five cards of one suit led by \(single)"
                case .fullHouse: holding = "a full house, three \(plural) and a pair of \(Self.plural(ranks[1]))"
                case .straightFlush: holding = "a straight flush, five cards in order and all one suit"
                }
            }
        } else if let hand = try? HandClass(cards: hero) {
            if hand.kind == .pair {
                holding = "a pair of \(plural(hand.high))"
            } else {
                holding =
                    "\(rankName(hand.high)) and \(rankName(hand.low)), \(hand.kind == .suited ? "of the same suit" : "of different suits")"
            }
        } else {
            holding = "your starting hand"
        }
        return "You have \(holding)."
    }
    private static func plural(_ rank: Rank) -> String { rank == .six ? "sixes" : rankName(rank) + "s" }
    private static func article(_ rank: Rank) -> String { rank == .ace || rank == .eight ? "an" : "a" }
    public static func rankName(_ rank: Rank) -> String {
        switch rank {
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
}
