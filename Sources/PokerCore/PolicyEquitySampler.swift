/// Local reusable distributions for querying one policy with many hypothetical holdings.
/// Rejection of the entire draw gives the same conditional distribution as EquityCalculator.
/// This never enters actual opponent play and never contains another player's private cards.
struct PolicyEquitySampler {
    private struct Distribution {
        let hands: [WeightedCombination]
        let cumulative: [Double]
    }
    private let distributions: [Distribution]
    private let board: [Card]
    private let deck: [Card]
    private let boardMask: UInt64
    private static let attemptsPerSample = 100

    init(board: [Card], opponents: [EquityOpponent]) {
        self.board = board
        boardMask = board.reduce(0) { $0 | $1.identityBit }
        deck = Deck().cards.filter { !board.contains($0) }
        distributions = opponents.map { opponent in
            let hands: [WeightedCombination]
            switch opponent {
            case .range(let range): hands = range.combinations(excluding: board)
            case .weighted(let combinations): hands = combinations
            case .exact(let cards): hands = [WeightedCombination(cards: cards, weight: 1)]
            }
            var total = 0.0
            let cumulative = hands.map {
                total += $0.weight
                return total
            }
            return Distribution(hands: hands, cumulative: cumulative)
        }
    }

    func calculate<Generator: RandomNumberGenerator>(hero: [Card], samples: Int, using random: inout Generator) throws
        -> Double
    {
        guard !distributions.isEmpty, distributions.allSatisfy({ !$0.hands.isEmpty }) else {
            throw EquityError.noCompatibleHoldings
        }
        let baseMask = hero.reduce(boardMask) { $0 | $1.identityBit }
        let missing = PokerRules.riverBoardCards - board.count
        let heroRiver = missing == 0 ? try HandEvaluator.evaluate(hero + board) : nil
        var holdings = Array(repeating: [Card](), count: distributions.count)
        var shares = 0.0
        var accepted = 0
        var attempts = 0
        while accepted < samples {
            attempts += 1
            guard attempts <= samples * Self.attemptsPerSample else { throw EquityError.samplingBudgetExceeded }
            var mask = baseMask
            var compatible = true
            for index in distributions.indices {
                let distribution = distributions[index]
                let ticket = Double.random(in: 0..<distribution.cumulative.last!, using: &random)
                var low = 0
                var high = distribution.hands.count - 1
                while low < high {
                    let middle = low + (high - low) / PokerRules.holeCards
                    if ticket < distribution.cumulative[middle] { high = middle } else { low = middle + 1 }
                }
                let hand = distribution.hands[low]
                if hand.mask & mask != 0 {
                    compatible = false
                    break
                }
                holdings[index] = hand.cards
                mask |= hand.mask
            }
            guard compatible else { continue }
            var completed = board
            // Draw only the missing cards. Rejection is uniform over the unused deck and
            // avoids allocating and filtering a fresh deck for every policy simulation.
            while completed.count < PokerRules.riverBoardCards {
                let card = deck[Int.random(in: deck.indices, using: &random)]
                if card.identityBit & mask == 0 {
                    completed.append(card)
                    mask |= card.identityBit
                }
            }
            let heroValue = try heroRiver ?? HandEvaluator.evaluate(hero + completed)
            var winners = 1
            var beaten = false
            for hand in holdings {
                let value = try HandEvaluator.evaluate(hand + completed)
                if value > heroValue {
                    beaten = true
                    break
                }
                if value == heroValue { winners += 1 }
            }
            if !beaten { shares += 1 / Double(winners) }
            accepted += 1
        }
        return shares / Double(samples)
    }
}
