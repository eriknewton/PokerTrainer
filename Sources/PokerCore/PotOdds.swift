/// Invalid pot, equity, tolerance, or draw inputs.
public enum PotOddsError: Error, Equatable, Sendable { case invalidAmount, invalidEquity, invalidCards }

/// A plain-English comparison of expected showdown share with the price of calling.
public enum CallVerdict: String, Sendable { case profitable, close, unprofitable }

/// The call's required equity and the excess (or shortfall) in fractional pot share.
public struct PotOddsComparison: Equatable, Sendable {
    /// Required equity: call / (pot before call + call).
    public let requiredEquity: Double
    /// Equity minus required equity; positive favors calling.
    public let margin: Double
    /// Close means within the caller's absolute tolerance, inclusive.
    public let verdict: CallVerdict
}

/// Immediate pot odds, without future bets, rake, or implied winnings.
public enum PotOdds {
    /// Coaching tolerance of two percentage points, a judgment rather than a poker rule.
    public static let closeMargin = 0.02

    /// Returns call / (pot + call). Pot includes every bet already paid, including the bet faced.
    /// A free check has price zero. Double conversion before addition avoids integer overflow.
    public static func price(call: Int, pot: Int) throws -> Double {
        guard call >= 0, pot >= 0 else { throw PotOddsError.invalidAmount }
        return call == 0 ? 0 : Double(call) / (Double(pot) + Double(call))
    }

    /// Compares finite equity in 0...1 with the immediate price; ignores later betting and side pots.
    public static func compare(
        equity: Double, call: Int, pot: Int,
        tolerance: Double = closeMargin
    ) throws -> PotOddsComparison {
        guard equity.isFinite, (0...1).contains(equity), tolerance.isFinite, (0...1).contains(tolerance) else {
            throw PotOddsError.invalidEquity
        }
        let required = try price(call: call, pot: pot)
        let margin = equity - required
        let verdict: CallVerdict
        if abs(margin) <= tolerance {
            verdict = .close
        } else if margin > 0 {
            verdict = .profitable
        } else {
            verdict = .unprofitable
        }
        return PotOddsComparison(requiredEquity: required, margin: margin, verdict: verdict)
    }
}

/// Potential next-card improvements, not guaranteed winning outs. Categories may overlap.
/// For example, an overcard may also complete a flush; use uniqueOuts to avoid double counting.
public struct DrawOuts: Equatable, Sendable {
    /// Cards completing a four-card flush involving at least one hero card.
    public let flush: Set<Card>
    /// Cards completing either end of four consecutive ranks (ace is never both high and low).
    public let openEndedStraight: Set<Card>
    /// Other one-card straight completions, including a wheel edge or double gutshot.
    public let gutshotStraight: Set<Card>
    /// Cards pairing a hole-card rank above every board rank.
    public let overcards: Set<Card>
    /// Distinct cards in any improvement category; some can still lose to an opponent.
    public var uniqueOuts: Set<Card> { flush.union(openEndedStraight).union(gutshotStraight).union(overcards) }

    /// Counts raw improvements on a flop or turn, excluding known cards and optional dead cards.
    /// Board-only draws and already-made straights/flushes are not described as hero draws.
    /// This is explanatory draw counting, not a substitute for range-based equity.
    public static func count(hero: [Card], board: [Card], deadCards: [Card] = []) throws -> DrawOuts {
        let known = hero + board + deadCards
        guard hero.count == PokerRules.holeCards,
            [PokerRules.flopBoardCards, PokerRules.turnBoardCards, PokerRules.riverBoardCards].contains(board.count),
            Set(known).count == known.count
        else { throw PotOddsError.invalidCards }
        var flush = Set<Card>()
        var openEnded = Set<Card>()
        var gutshot = Set<Card>()
        var overcards = Set<Card>()
        if board.count == PokerRules.riverBoardCards {
            return DrawOuts(flush: flush, openEndedStraight: openEnded, gutshotStraight: gutshot, overcards: overcards)
        }
        let holding = hero + board
        let ranks = Set(holding.map { $0.rank.rawValue })
        let windows = (Rank.five.rawValue...Rank.ace.rawValue).map { high -> Set<Int> in
            high == Rank.five.rawValue
                ? Set([
                    Rank.ace.rawValue, Rank.two.rawValue, Rank.three.rawValue, Rank.four.rawValue, Rank.five.rawValue,
                ]) : Set((high - PokerRules.cardsPerHand + 1)...high)
        }
        let madeStraight = windows.contains { $0.isSubset(of: ranks) }
        let boardRanks = Set(board.map { $0.rank.rawValue })
        var straightRanks = Set<Int>()
        var openRanks = Set<Int>()
        if !madeStraight {
            for window in windows where window.subtracting(ranks).count == 1 {
                let present = window.intersection(ranks)
                // At least one necessary rank must come from a hole card.
                if !present.isSubset(of: boardRanks) { straightRanks.formUnion(window.subtracting(ranks)) }
            }
            let drawLength = PokerRules.cardsPerHand - 1
            for low in Rank.two.rawValue...(Rank.king.rawValue - drawLength + 1) {
                let consecutive = Set(low..<(low + drawLength))
                let lowerEnd = low == Rank.two.rawValue ? Rank.ace.rawValue : low - 1
                let upperEnd = low + drawLength
                if consecutive.isSubset(of: ranks), straightRanks.contains(lowerEnd), straightRanks.contains(upperEnd) {
                    openRanks.formUnion([lowerEnd, upperEnd])
                }
            }
        }
        let excluded = Set(known)
        let topBoardRank = board.map(\.rank).max()!
        let hasMadeHand = ((try? HandEvaluator.evaluate(holding))?.category ?? .highCard) > .highCard
        for card in Deck().cards where !excluded.contains(card) {
            if holding.filter({ $0.suit == card.suit }).count == PokerRules.cardsPerHand - 1,
                hero.contains(where: { $0.suit == card.suit })
            {
                flush.insert(card)
            }
            if straightRanks.contains(card.rank.rawValue) {
                if openRanks.contains(card.rank.rawValue) { openEnded.insert(card) } else { gutshot.insert(card) }
            }
            if !hasMadeHand, hero.filter({ $0.rank == card.rank }).count == 1, card.rank > topBoardRank {
                overcards.insert(card)
            }
        }
        return DrawOuts(flush: flush, openEndedStraight: openEnded, gutshotStraight: gutshot, overcards: overcards)
    }
}
