/// Your outs: the unseen cards that would turn your hand into a stronger kind of hand, grouped by the
/// hand each one makes, with the chance that one of them comes.
///
/// Outs are counted from your two cards and the board only; opponents' cards are unknown, so every
/// card you cannot see is still possible. An out improves your own hand, not just the board: a card
/// that gives everyone the same pair or the same straight is not yours. An out is not a sure win,
/// because an opponent can still hold or make something better.
public struct HandOuts: Sendable, Equatable {
    /// The cards that make one kind of hand, each card counted only in the strongest group it makes.
    public struct Group: Sendable, Equatable {
        public let category: HandCategory
        public let cards: Set<Card>
        /// "Flush", "Straight", "Top pair": the hand these cards make.
        public var name: String { category == .onePair ? "Top pair" : category.description }
        /// "a flush", "top pair", "two pair": the hand as it reads after "for".
        public var phrase: String {
            switch category {
            case .straight, .flush, .fullHouse, .straightFlush: "a " + name.lowercased()
            default: name.lowercased()
            }
        }
        /// "any heart", "the queen of hearts", or "a nine or a four": which cards these are, in words.
        public var which: String {
            let suits = Set(cards.map(\.suit))
            if category == .flush, suits.count == 1, let suit = suits.first { return "any \(Self.suitName(suit))" }
            if category == .straightFlush {
                return cards.sorted { $0.rank != $1.rank ? $0.rank > $1.rank : $0.suit.rawValue < $1.suit.rawValue }
                    .map { "the \(HandWording.rankName($0.rank)) of \(Self.suitName($0.suit))s" }
                    .joined(separator: " or ")
            }
            let ranks = Set(cards.map(\.rank)).sorted(by: >).map { HandWording.rankName($0) }
            return ranks.map { ($0 == "ace" || $0 == "eight" ? "an " : "a ") + $0 }.joined(separator: " or ")
        }
        static func suitName(_ suit: Suit) -> String {
            switch suit {
            case .clubs: "club"
            case .diamonds: "diamond"
            case .hearts: "heart"
            case .spades: "spade"
            }
        }
    }

    /// The kind of hand you hold now.
    public let current: HandCategory
    /// Strongest hand first.
    public let groups: [Group]
    /// Cards you cannot see: the deck less your two cards and the board.
    public let unseen: Int
    /// Board cards still to come: two after the flop, one after the turn.
    public let cardsToCome: Int

    public var outs: Int { groups.reduce(0) { $0 + $1.cards.count } }

    /// The chance the very next card is one of your outs.
    public var nextCard: Double { Double(outs) / Double(unseen) }

    /// The chance at least one of the next two cards is an out, when two are still to come; nil after
    /// the turn. It counts one-card improvements only, not hands that need both cards.
    public var byRiver: Double? {
        guard cardsToCome == 2 else { return nil }
        let misses = Double(unseen - outs)
        let total = Double(unseen)
        return 1 - (misses * (misses - 1)) / (total * (total - 1))
    }

    /// "Flush 9 · Straight 3", strongest first.
    public var summary: String { groups.map { "\($0.name) \($0.cards.count)" }.joined(separator: " · ") }

    /// Counts outs after the flop or the turn. Nil before the flop, on the river (no cards to come),
    /// or for invalid cards. An empty `groups` means nothing unseen improves the hand.
    public static func count(hero: [Card], board: [Card]) -> HandOuts? {
        let known = hero + board
        guard hero.count == PokerRules.holeCards,
            [PokerRules.flopBoardCards, PokerRules.turnBoardCards].contains(board.count),
            Set(known).count == known.count,
            let now = try? HandEvaluator.evaluate(known)
        else { return nil }
        let heroRanks = Set(hero.map(\.rank))
        let topBoard = board.map(\.rank).max()!
        let boardNow = boardCategory(board)
        var byCategory: [HandCategory: Set<Card>] = [:]
        let seen = Set(known)
        for card in Deck().cards where !seen.contains(card) {
            guard let next = try? HandEvaluator.evaluate(known + [card]), next.category > now.category else { continue }
            // The improvement must be yours: the board with this card alone must not make it too.
            guard next.category > boardCategory(board + [card]) else { continue }
            switch next.category {
            case .onePair:
                // Only a pair above every board card counts; a lower pair rarely wins.
                guard heroRanks.contains(card.rank), card.rank > topBoard else { continue }
            case .twoPair:
                // The card must pair one of your own cards, not the board. If the board is already
                // paired (so your "one pair" is just the board pair), only pairing an overcard counts.
                guard heroRanks.contains(card.rank) else { continue }
                if boardNow == .onePair, now.category == .onePair, card.rank < topBoard { continue }
            case .threeOfAKind:
                guard heroRanks.contains(card.rank) else { continue }
            default:
                break
            }
            byCategory[next.category, default: []].insert(card)
        }
        let groups = byCategory.map { Group(category: $0.key, cards: $0.value) }
            .sorted { $0.category > $1.category }
        return HandOuts(
            current: now.category, groups: groups,
            unseen: Deck().cards.count - known.count,
            cardsToCome: PokerRules.riverBoardCards - board.count)
    }

    /// The best kind of hand the board cards alone make. Fewer than five cards can only pair up.
    static func boardCategory(_ cards: [Card]) -> HandCategory {
        if cards.count >= PokerRules.cardsPerHand, let value = try? HandEvaluator.evaluate(cards) {
            return value.category
        }
        let counts = Dictionary(grouping: cards, by: \.rank).values.map(\.count).sorted(by: >)
        switch (counts.first ?? 0, counts.dropFirst().first ?? 0) {
        case (4, _): return .fourOfAKind
        case (3, 2...): return .fullHouse
        case (3, _): return .threeOfAKind
        case (2, 2...): return .twoPair
        case (2, _): return .onePair
        default: return .highCard
        }
    }
}
