import Foundation

extension CoachExplanation {
    struct Board {
        var flush: Bool
        var straight: Bool
        var sentence: String
    }
    static func boardFacts(_ cards: [Card]) -> Board {
        guard cards.count < PokerRules.riverBoardCards else {
            return Board(
                flush: false, straight: false, sentence: "There are no cards left to come, so no draws remain.")
        }
        let flush = Suit.allCases.first { suit in cards.filter { $0.suit == suit }.count >= PokerRules.holeCards }
        var ranks = Set(cards.map { $0.rank.rawValue })
        if ranks.contains(Rank.ace.rawValue) { ranks.insert(Rank.two.rawValue - 1) }
        let straight = (Rank.two.rawValue - 1...Rank.ten.rawValue).contains { low in
            ranks.filter { (low..<(low + PokerRules.cardsPerHand)).contains($0) }.count
                >= CoachThresholds.wetConnectedRanks
        }
        var pieces: [String] = []
        if let flush {
            let suitName: String
            switch flush {
            case .clubs: suitName = "clubs"
            case .diamonds: suitName = "diamonds"
            case .hearts: suitName = "hearts"
            case .spades: suitName = "spades"
            }
            pieces.append("\(cards.filter { $0.suit == flush }.count) \(suitName), so flush draws are possible")
        }
        if straight { pieces.append("nearby ranks that allow straight draws") }
        let sentence =
            pieces.isEmpty
            ? "The board has no flush or straight draws to complete on the next card."
            : "The board has \(pieces.joined(separator: " and "))."
        return Board(flush: flush != nil, straight: straight, sentence: sentence)
    }
    static func commonDraw(_ spot: CoachSpot, preferFlush: Bool) -> (kind: String, count: Int)? {
        let context = spot.context
        guard let opponent = spot.relevantOpponent else { return nil }
        let hands = RuleBasedPolicy(personality: opponent.personality, skill: .regular).playingRange(
            for: opponent.position
        )
        .combinations(excluding: context.holeCards + context.board)
        var counts: [Int: Double] = [:]
        for hand in hands {
            if preferFlush {
                for suit in Suit.allCases
                where hand.cards.contains(where: { $0.suit == suit })
                    && (hand.cards + context.board).filter({ $0.suit == suit }).count == PokerRules.cardsPerHand - 1
                {
                    let cardsPerSuit = PokerRules.cardsPerDeck / PokerRules.suitCount
                    let remaining =
                        cardsPerSuit - (hand.cards + context.board + context.holeCards).filter { $0.suit == suit }.count
                    counts[remaining, default: 0] += hand.weight
                }
            } else if let draw = try? DrawOuts.count(
                hero: hand.cards, board: context.board, deadCards: context.holeCards)
            {
                let count = draw.openEndedStraight.union(draw.gutshotStraight).count
                if count > 0 { counts[count, default: 0] += hand.weight }
            }
        }
        guard
            let count = counts.keys.sorted(by: { counts[$0] == counts[$1] ? $0 < $1 : counts[$0]! > counts[$1]! }).first
        else { return nil }
        return (preferFlush ? "flush" : "straight", count)
    }
}
