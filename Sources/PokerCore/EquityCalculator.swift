/// The stated assumption about one opponent's private holding.
public enum EquityOpponent: Equatable, Sendable {
    case exact([Card])
    case range(HandRange)
    /// Physical holdings whose frequencies depend on the board and observed action.
    case weighted([WeightedCombination])
}

/// Invalid odds inputs, impossible joint ranges, or a rejection-sampling budget exhausted.
public enum EquityError: Error, Equatable, Sendable {
    case invalidCards, invalidBoard, invalidOpponents, invalidBudget
    case noCompatibleHoldings, samplingBudgetExceeded
}

/// Showdown probabilities under the supplied opponent assumptions, with no future folding.
public struct EquityResult: Equatable, Sendable {
    /// Probability of being the sole winner.
    public let win: Double
    /// Probability of tying for the best hand (not the fractional share of those ties).
    public let tie: Double
    /// Expected pot share: wins plus each tie divided by its number of winners.
    public let equity: Double
    /// Evaluated complete deals; exact deals can have different probability weights.
    public let sampleCount: Int
    /// Whether all compatible holdings and board runouts were enumerated.
    public let isExact: Bool
    /// Assumptions used for this calculation, suitable for a coach's explanation.
    public let opponents: [EquityOpponent]
}

/// Exact or reproducible sampled hold'em showdown equity, reusing HandEvaluator.
/// Range weights multiply across opponents, conditioned on all cards being distinct.
/// Folded players' unknown cards and unseen burns are marginalized out, not guessed.
public enum EquityCalculator {
    /// Default Monte Carlo budget, chosen for interactive coaching rather than precision solving.
    public static let defaultSampleCount = 10_000
    /// Conservative maximum deal count for automatic exact enumeration (a latency judgment).
    public static let defaultExactThreshold = 50_000
    private static let maximumBudget = 1_000_000
    private static let attemptsPerSample = 100
    private static let deck = Deck().cards

    /// Computes equity for two hero cards, 0/3/4/5 board cards, and 1...8 opponents.
    /// Known cards must be distinct; ranges are blocked by hero, board, and all exact opponents.
    /// Enumerates if the conservative joint-deal bound fits exactThreshold; zero forces sampling.
    /// Sampling returns exactly sampleCount accepted deals or throws, never a partial estimate.
    /// Both budgets are capped at one million deals; sampleCount must be positive.
    /// Extremely conflicting weighted ranges can exhaust the bounded rejection budget.
    public static func calculate<R: RandomNumberGenerator>(
        hero: [Card], board: [Card], opponents: [EquityOpponent],
        sampleCount: Int = defaultSampleCount, exactThreshold: Int = defaultExactThreshold,
        using generator: inout R
    ) throws -> EquityResult {
        let distributions = try preparedDistributions(
            hero: hero, board: board, opponents: opponents, sampleCount: sampleCount, exactThreshold: exactThreshold)
        let missing = PokerRules.riverBoardCards - board.count
        let available = PokerRules.cardsPerDeck - hero.count - board.count - opponents.count * PokerRules.holeCards
        var bound = choose(available, missing, cap: exactThreshold + 1)
        for distribution in distributions {
            bound = min(Double(exactThreshold + 1), bound * Double(distribution.count))
        }
        let exact = exactThreshold > 0 && bound <= Double(exactThreshold)
        let baseMask = (hero + board).reduce(UInt64(0)) { $0 | $1.identityBit }
        let compactDistributions = distributions.map { combos in
            combos.map { CompactCombo(first: $0.cards[0], second: $0.cards[1], mask: $0.mask, weight: $0.weight) }
        }
        var boardMasks = HandEvaluator.HandMasks()
        for card in board { boardMasks.add(card) }
        var totals = ShowdownTotals(heroFirst: hero[0], heroSecond: hero[1], opponentCount: opponents.count)

        if exact {
            try enumerate(
                compactDistributions, boardCount: board.count, boardMasks: boardMasks,
                baseMask: baseMask, totals: &totals)
        } else {
            try sample(
                compactDistributions, boardMasks: boardMasks, baseMask: baseMask, missing: missing,
                sampleCount: sampleCount, totals: &totals, using: &generator)
        }
        return EquityResult(
            win: totals.wins / totals.totalWeight, tie: totals.ties / totals.totalWeight,
            equity: totals.shares / totals.totalWeight,
            sampleCount: totals.evaluated, isExact: exact, opponents: opponents)
    }

    private struct CompactCombo {
        let first: Card
        let second: Card
        let mask: UInt64
        let weight: Double
    }

    private static func choose(_ availableCards: Int, _ cardsToChoose: Int, cap: Int) -> Double {
        guard cardsToChoose > 0 else { return 1 }
        var result = 1.0
        for index in 1...cardsToChoose {
            result *= Double(availableCards - cardsToChoose + index) / Double(index)
            if result > Double(cap) { return Double(cap) }
        }
        return result
    }

    /// Validation precedes all sampling, and common scaling avoids underflow without changing relative weights.
    private static func preparedDistributions(
        hero: [Card], board: [Card], opponents: [EquityOpponent], sampleCount: Int, exactThreshold: Int
    ) throws -> [[WeightedCombination]] {
        guard hero.count == PokerRules.holeCards else { throw EquityError.invalidCards }
        guard
            [
                PokerRules.preflopBoardCards, PokerRules.flopBoardCards, PokerRules.turnBoardCards,
                PokerRules.riverBoardCards,
            ].contains(board.count)
        else { throw EquityError.invalidBoard }
        guard (1..<TableRules.maximumSeats).contains(opponents.count) else { throw EquityError.invalidOpponents }
        guard (1...maximumBudget).contains(sampleCount), (0...maximumBudget).contains(exactThreshold) else {
            throw EquityError.invalidBudget
        }
        var known = hero + board
        for opponent in opponents {
            if case .exact(let cards) = opponent {
                guard cards.count == PokerRules.holeCards else { throw EquityError.invalidCards }
                known += cards
            }
        }
        guard Set(known).count == known.count else { throw EquityError.invalidCards }
        let knownMask = known.reduce(UInt64(0)) { $0 | $1.identityBit }
        for opponent in opponents {
            if case .weighted(let combinations) = opponent {
                guard
                    combinations.allSatisfy({
                        $0.cards.count == PokerRules.holeCards && Set($0.cards).count == PokerRules.holeCards
                            && $0.weight.isFinite && (0...1).contains($0.weight)
                    }),
                    Set(combinations.map(\.mask)).count == combinations.count
                else { throw EquityError.invalidCards }
            }
        }
        let distributions = opponents.map { opponent -> [WeightedCombination] in
            let combinations: [WeightedCombination]
            switch opponent {
            case .exact(let cards): combinations = [WeightedCombination(cards: cards, weight: 1)]
            case .range(let range): combinations = range.combinations(excluding: known)
            case .weighted(let hands): combinations = hands.filter { $0.weight > 0 && $0.mask & knownMask == 0 }
            }
            // A common scale cancels when conditioning; normalize to avoid underflow for
            // ranges whose frequencies are all extremely small.
            let scale = combinations.map(\.weight).max() ?? 1
            return combinations.map { WeightedCombination(cards: $0.cards, weight: $0.weight / scale) }
        }
        guard distributions.allSatisfy({ !$0.isEmpty }) else { throw EquityError.noCompatibleHoldings }
        return distributions
    }

    /// Exact runouts retain opponent order and multiply weights along the same recursion path,
    /// using stack-allocated HandMasks with zero inner-loop heap allocations.
    private static func enumerate(
        _ distributions: [[CompactCombo]], boardCount: Int, boardMasks: HandEvaluator.HandMasks,
        baseMask: UInt64, totals: inout ShowdownTotals
    ) throws {
        var remaining: [Card] = []
        remaining.reserveCapacity(PokerRules.cardsPerDeck)

        func runouts(from start: Int, needed: Int, masks: HandEvaluator.HandMasks, weight: Double) {
            if needed == 0 {
                totals.score(masks, weight: weight)
                return
            }
            guard start <= remaining.count - needed else { return }
            for index in start...(remaining.count - needed) {
                var next = masks
                next.add(remaining[index])
                runouts(from: index + 1, needed: needed - 1, masks: next, weight: weight)
            }
        }
        let needed = PokerRules.riverBoardCards - boardCount
        func assign(_ index: Int, mask: UInt64, weight: Double) {
            if index == distributions.count {
                if needed == 0 {
                    totals.score(boardMasks, weight: weight)
                } else {
                    remaining.removeAll(keepingCapacity: true)
                    for card in deck where card.identityBit & mask == 0 { remaining.append(card) }
                    runouts(from: 0, needed: needed, masks: boardMasks, weight: weight)
                }
                return
            }
            for combo in distributions[index] where combo.mask & mask == 0 {
                totals.holdingsFirst[index] = combo.first
                totals.holdingsSecond[index] = combo.second
                assign(index + 1, mask: mask | combo.mask, weight: weight * combo.weight)
            }
        }
        assign(0, mask: baseMask, weight: 1)
        guard totals.totalWeight > 0 else { throw EquityError.noCompatibleHoldings }
    }

    /// Rejecting a joint draw preserves the supplied conditional distribution across opponents,
    /// reusing a preallocated card buffer and stack-allocated HandMasks.
    private static func sample<Generator: RandomNumberGenerator>(
        _ distributions: [[CompactCombo]], boardMasks: HandEvaluator.HandMasks, baseMask: UInt64, missing: Int,
        sampleCount: Int, totals: inout ShowdownTotals, using generator: inout Generator
    ) throws {
        let cumulative = distributions.map { combos in
            var sum = 0.0
            return combos.map { combo in
                sum += combo.weight
                return sum
            }
        }
        var remaining: [Card] = []
        remaining.reserveCapacity(PokerRules.cardsPerDeck)
        var attempts = 0
        while totals.evaluated < sampleCount {
            attempts += 1
            guard attempts <= sampleCount * attemptsPerSample else { throw EquityError.samplingBudgetExceeded }
            var mask = baseMask
            var compatible = true
            // Reject the entire joint draw on collision. Sequentially renormalizing each
            // opponent's available range would bias earlier opponents' probabilities.
            for index in distributions.indices {
                let cumulativeWeights = cumulative[index]
                let ticket = Double.random(in: 0..<cumulativeWeights.last!, using: &generator)
                var low = 0
                var high = cumulativeWeights.count - 1
                while low < high {
                    let middle = low + (high - low) / PokerRules.holeCards
                    if ticket < cumulativeWeights[middle] { high = middle } else { low = middle + 1 }
                }
                let combo = distributions[index][low]
                if combo.mask & mask != 0 {
                    compatible = false
                    break
                }
                mask |= combo.mask
                totals.holdingsFirst[index] = combo.first
                totals.holdingsSecond[index] = combo.second
            }
            guard compatible else { continue }
            var completed = boardMasks
            if missing > 0 {
                remaining.removeAll(keepingCapacity: true)
                for card in deck where card.identityBit & mask == 0 { remaining.append(card) }
                // Partial Fisher-Yates uses exactly one board-card selection per missing card.
                for offset in 0..<missing {
                    let pick = Int.random(in: offset..<remaining.count, using: &generator)
                    remaining.swapAt(offset, pick)
                    completed.add(remaining[offset])
                }
            }
            totals.score(completed, weight: 1)
        }
    }

    /// Exact and sampled deals accumulate in visit order so their rounding remains reproducible.
    private struct ShowdownTotals {
        let heroFirst: Card
        let heroSecond: Card
        var holdingsFirst: [Card]
        var holdingsSecond: [Card]
        var wins = 0.0
        var ties = 0.0
        var shares = 0.0
        var totalWeight = 0.0
        var evaluated = 0

        init(heroFirst: Card, heroSecond: Card, opponentCount: Int) {
            self.heroFirst = heroFirst
            self.heroSecond = heroSecond
            let placeholder = Card(rank: .two, suit: .clubs)
            holdingsFirst = Array(repeating: placeholder, count: opponentCount)
            holdingsSecond = Array(repeating: placeholder, count: opponentCount)
        }

        @inline(__always)
        mutating func score(_ completedBoard: HandEvaluator.HandMasks, weight: Double) {
            var heroMasks = completedBoard
            heroMasks.add(heroFirst)
            heroMasks.add(heroSecond)
            let heroValue = HandEvaluator.evaluate(heroMasks)
            var winners = 1
            var beaten = false
            for index in holdingsFirst.indices {
                var oppMasks = completedBoard
                oppMasks.add(holdingsFirst[index])
                oppMasks.add(holdingsSecond[index])
                let value = HandEvaluator.evaluate(oppMasks)
                if value > heroValue {
                    beaten = true
                    break
                }
                if value == heroValue { winners += 1 }
            }
            if !beaten {
                if winners == 1 { wins += weight } else { ties += weight }
                shares += weight / Double(winners)
            }
            totalWeight += weight
            evaluated += 1
        }
    }
}
