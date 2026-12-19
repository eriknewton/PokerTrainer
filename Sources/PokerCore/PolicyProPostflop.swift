/// The pros after the flop. Value bets and bluffs share the same lines and sizes, so the size never
/// tells you which one it is; how often they bluff rises and falls with how often you fold.
extension RuleBasedPolicy {
    func proPostflop<Generator: RandomNumberGenerator>(
        _ context: PolicyContext, estimate: PolicyEquitySampler?, using generator: inout Generator
    ) -> PolicyDecision? {
        let opponents = opponentAssumptions(in: context)
        let equity: Double?
        if let estimate {
            equity = try? estimate.calculate(hero: context.holeCards, samples: skill.samples, using: &generator)
        } else {
            equity = try? EquityCalculator.calculate(
                hero: context.holeCards, board: context.board, opponents: opponents, sampleCount: skill.samples,
                exactThreshold: 0, using: &generator
            ).equity
        }
        guard let equity else { return nil }
        let read = BoardRead(hole: context.holeCards, board: context.board)
        let spot = ProSpot(context: context, equity: equity, board: read, opponents: opponents.count)
        if context.legalActions.callAmount ?? 0 > 0 { return facingBet(spot, using: &generator) }
        return firstToBet(spot, using: &generator)
    }

    /// Nobody has bet on this street yet.
    private func firstToBet<Generator: RandomNumberGenerator>(
        _ spot: ProSpot, using generator: inout Generator
    ) -> PolicyDecision? {
        let context = spot.context
        let style = proStyle
        let street = context.state
        let trapTicket = Double.random(in: 0..<1, using: &generator)
        let line = lineTactic(spot)
        let foldFactor = streetFoldFactor(context)
        let checkRaiseFactor = readFactor(
            \.checkRaises, population: PopulationHabits.checkRaises,
            trust: PopulationHabits.trustPostflop, context: context)
        if spot.equity >= ProTuning.monster && street != .river && spot.opponents == 1 && trapTicket < style.trap {
            return .init(action: .check, tactic: .trap)
        }
        var valueLine = spot.valueLine
        var thin = false
        let targetLoose =
            target != context.seat && context.liveOpponents.contains(target)
            && (read?.playsHand.share(minimum: PopulationHabits.trustPreflop) ?? 0) > ProTuning.looseVpip
        if callsTooMuch(context) || style.thinValue || targetLoose {
            // Against a player who calls too often, bet hands a little weaker for value (and stop bluffing).
            valueLine -= ProTuning.thinValueDiscount
            thin = spot.equity < spot.valueLine
        }
        // Apply image sizing equally to value and bluffs so bet size never leaks hand strength.
        let imageSize = imageFactor(context, imageValueFactor)
        if spot.equity >= valueLine {
            // Protect the checks: on the turn and river some good hands check too, so a check from a
            // pro is never a white flag you can always bet into (research guardrail 5).
            let checkProtectRate = min(0.35, ProTuning.protectChecks * max(1, checkRaiseFactor))
            if street != .flop, !callsTooMuch(context), spot.equity < ProTuning.monster,
                Double.random(in: 0..<1, using: &generator) < checkProtectRate
            {
                return .init(action: .check)
            }
            // Polarize overbets strictly to nutted hands (never thin value) and bluffs.
            let canOverbet =
                (line.kind == .barrel || line.kind == .river) && spot.equity >= ProTuning.monster
            let overbet = canOverbet && Double.random(in: 0..<1, using: &generator) < style.overbet
            let tactic: PressureTactic? = overbet ? .overbet : thin ? .thinValue : line.tactic
            let fraction = line.fraction(overbet: overbet, small: style.smallBets)
            return bet(spot, fraction: fraction * imageSize, tactic: tactic, using: &generator)
                ?? .init(action: .check)
        }
        guard !callsTooMuch(context) else { return .init(action: .check) }
        let bluffRate: Double
        switch line.kind {
        case .followUp:
            let base = spot.board.dry ? style.followUpDry : style.followUpWet
            bluffRate = base * (spot.board.draw ? ProTuning.drawBoost : 1)
        case .barrel:
            guard spot.board.draw || spot.board.scare || spot.equity >= ProTuning.someEquity else {
                return .init(action: .check)
            }
            bluffRate = style.barrel * (spot.board.scare ? ProTuning.scareBoost : 1)
        case .river:
            // Medium hands check and hope to win at showdown; only hands that have missed bluff.
            guard spot.equity < ProTuning.missed else { return .init(action: .check) }
            bluffRate = style.riverBluff * (spot.board.scare ? ProTuning.scareBoost : 1)
        case .afterChecks:
            bluffRate = style.afterChecks
        case .takeAway:
            bluffRate = max(style.float, style.afterChecks)
        case .none:
            bluffRate = spot.board.draw ? style.afterChecks * ProTuning.drawBoost / 2 : 0
        }
        let multiway = Double(spot.opponents * spot.opponents)
        let image = imageFactor(context, imageBluffFactor)
        // If target rarely check-raises, attack their checks more; if they check-raise often, bluff less.
        let checkRaiseDampener = street != .river ? (1.0 / checkRaiseFactor) : 1.0
        let bluffTicket = Double.random(in: 0..<1, using: &generator)
        guard bluffTicket < min(1, bluffRate * foldFactor * image * checkRaiseDampener / multiway) else {
            return .init(action: .check)
        }
        let canOverbet = line.kind == .barrel || line.kind == .river
        let overbet = canOverbet && Double.random(in: 0..<1, using: &generator) < style.overbet
        let tactic: PressureTactic? = overbet ? .overbet : line.tactic
        return bet(
            spot, fraction: line.fraction(overbet: overbet, small: style.smallBets) * imageSize,
            tactic: tactic, using: &generator) ?? .init(action: .check)
    }

    /// Someone has bet into us.
    private func facingBet<Generator: RandomNumberGenerator>(
        _ spot: ProSpot, using generator: inout Generator
    ) -> PolicyDecision? {
        let context = spot.context
        let style = proStyle
        let call = context.legalActions.callAmount ?? 0
        let price = (try? PotOdds.price(call: call, pot: context.potAvailableToCall)) ?? 1
        let bettor = context.aggressor(on: context.state)
        let againstYou = bettor == target && spot.opponents == 1
        let raiseFolds = readFactor(
            \.foldsToRaise, population: PopulationHabits.foldsToRaise,
            trust: PopulationHabits.trustPostflop, context: context)
        let isFollowUpBet =
            againstYou && context.state == .flop && context.preflopAggressor == target
        let cbetFactor =
            isFollowUpBet
            ? readFactor(
                \.followsUp, population: PopulationHabits.followsUp,
                trust: PopulationHabits.trustPostflop, context: context)
            : 1.0
        let ticket = Double.random(in: 0..<1, using: &generator)
        let checkedFirst = context.checked(context.seat, on: context.state)
        if spot.equity >= ProTuning.monster {
            if context.state == .flop && ticket < style.trap { return .init(action: .call, tactic: .trap) }
            return raise(spot, tactic: checkedFirst ? .checkRaise : againstYou ? .raiseBet : nil, using: &generator)
        }
        if againstYou && context.state != .river && context.legalActions.raiseRange != nil {
            let semiBluff = spot.board.draw || spot.board.backdoor && context.state == .flop
            let strong = spot.equity >= spot.valueLine
            let raisePressure = min(ProTuning.trustedCeiling, raiseFolds * cbetFactor)
            if checkedFirst && (semiBluff || strong)
                && ticket < (strong ? ProTuning.valueRaise : style.checkRaise * raisePressure)
            {
                return raise(spot, tactic: .checkRaise, using: &generator)
            }
            if !checkedFirst && context.state == .flop && spot.board.dry && context.actsLast
                && (semiBluff || strong)
                && ticket < (strong ? ProTuning.valueRaise : style.checkRaise * raisePressure / 2)
            {
                return raise(spot, tactic: .raiseBet, using: &generator)
            }
        }
        if spot.equity + ProTuning.callCushion >= price { return .init(action: .call) }
        // Float: call in position with some chance, planning to take the pot when you check.
        if againstYou && context.state == .flop && context.actsLast && spot.equity >= ProTuning.floatEquity
            && price <= ProTuning.floatPrice && ticket < min(1, style.float * cbetFactor)
        {
            return .init(action: .call)
        }
        return .init(action: context.legalActions.canCheck ? .check : .fold)
    }

    // MARK: Helpers

    private func bet<Generator: RandomNumberGenerator>(
        _ spot: ProSpot, fraction: Double, tactic: PressureTactic?, using generator: inout Generator
    ) -> PolicyDecision? {
        let context = spot.context
        guard let range = context.legalActions.betRange else { return nil }
        // When the bet would leave less than a pot behind, a pro just puts it all in.
        let desired = Double(context.pot) * fraction * sizingFactor(using: &generator)
        let behind = Double(range.upperBound) - desired
        if behind < Double(context.pot) * ProTuning.allInRemainder || spot.context.stackToPot <= ProTuning.shortStack {
            return .init(action: .bet(range.upperBound), tactic: .stackPressure)
        }
        return .init(action: .bet(clamped(desired, to: range)), tactic: tactic)
    }

    private func raise<Generator: RandomNumberGenerator>(
        _ spot: ProSpot, tactic: PressureTactic?, using generator: inout Generator
    ) -> PolicyDecision? {
        let context = spot.context
        guard let range = context.legalActions.raiseRange else { return .init(action: .call) }
        let facing = Double(context.seats.map(\.streetBet).max() ?? 0)
        // Use a pot-aware raise size rather than a raw 3x on tiny or huge bets.
        let potRaise = facing + Double(context.pot) * ProTuning.raisePotShare
        let desired =
            max(facing * ProTuning.minRaiseMultiple, min(facing * ProTuning.raiseMultiple, potRaise))
            * sizingFactor(using: &generator)
        if Double(range.upperBound) - desired < Double(context.pot) * ProTuning.allInRemainder {
            return .init(action: .raise(to: range.upperBound), tactic: .stackPressure)
        }
        return .init(action: .raise(to: clamped(desired, to: range)), tactic: tactic)
    }

    /// A shown hand changes play only against the player it was shown to, while they are in the hand.
    private func imageFactor(_ context: PolicyContext, _ factor: Double) -> Double {
        context.liveOpponents.contains(target) ? factor : 1
    }

    /// The fold factor for the street being played, from your read (capped within research bounds).
    private func streetFoldFactor(_ context: PolicyContext) -> Double {
        let rate: KeyPath<PlayerRead, PlayerRead.Rate>
        let population: Double
        switch context.state {
        case .flop: (rate, population) = (\.foldsToFlopBet, PopulationHabits.foldsToFlopBet)
        case .turn: (rate, population) = (\.foldsToTurnBet, PopulationHabits.foldsToTurnBet)
        default: (rate, population) = (\.foldsToRiverBet, PopulationHabits.foldsToRiverBet)
        }
        return readFactor(
            rate, population: population, trust: PopulationHabits.trustPostflop, context: context)
    }

    /// Whether you call bets far more often than a typical player (a pro stops bluffing you).
    func callsTooMuch(_ context: PolicyContext) -> Bool {
        guard let read, !context.seats[target].folded, context.liveOpponents.contains(target),
            let calls = read.callsDown.share(minimum: PopulationHabits.trustPostflop)
        else { return false }
        return calls >= ProTuning.callingStation
    }

    private func lineTactic(_ spot: ProSpot) -> ProLine {
        let context = spot.context
        let previous = context.previousStreet ?? .preflop
        let previousAggressor = previous == .preflop ? context.preflopAggressor : context.aggressor(on: previous)
        let checkedThrough = previous != .preflop && context.actions(on: previous).allSatisfy { $0.action == .check }
        let targetChecked = context.checked(target, on: context.state) && context.liveOpponents.contains(target)
        if previousAggressor == context.seat {
            switch context.state {
            case .flop: return ProLine(kind: .followUp, scare: false)
            case .turn: return ProLine(kind: .barrel, scare: spot.board.scare)
            default: return ProLine(kind: .river, scare: spot.board.scare)
            }
        }
        if previousAggressor == target && targetChecked { return ProLine(kind: .takeAway, scare: false) }
        if checkedThrough || targetChecked { return ProLine(kind: .afterChecks, scare: false) }
        return ProLine(kind: .none, scare: false)
    }
}

/// The betting line a pro is on this street, which names the move and picks the size.
struct ProLine {
    enum Kind { case followUp, barrel, river, afterChecks, takeAway, none }
    let kind: Kind
    let scare: Bool

    var tactic: PressureTactic? {
        switch kind {
        case .followUp: .followUp
        case .barrel: scare ? .scareCard : .barrel
        case .river: scare ? .scareCard : .riverPressure
        case .afterChecks: .afterChecks
        case .takeAway: .takeAway
        case .none: nil
        }
    }

    /// Bet size as a share of the pot. Strong hands and bluffs always share the same size on a line.
    func fraction(overbet: Bool, small: Bool) -> Double {
        if small && [.followUp, .afterChecks, .takeAway].contains(kind) { return ProTuning.quarterPot }
        return switch kind {
        case .followUp: ProTuning.smallBet
        case .barrel: overbet ? ProTuning.turnOverbet : ProTuning.bigBet
        case .river: overbet ? ProTuning.riverOverbet : ProTuning.bigBet
        case .afterChecks, .takeAway: ProTuning.halfPot
        case .none: ProTuning.halfPot
        }
    }
}

/// One postflop decision's inputs.
struct ProSpot {
    let context: PolicyContext
    let equity: Double
    let board: BoardRead
    let opponents: Int
    /// The chance to win needed to bet for value: higher against more players.
    var valueLine: Double { ProTuning.valueLine + Double(max(0, opponents - 1)) * ProTuning.extraOpponent }
}

/// What the cards show about draws and scary cards, for the hand that holds `hole`.
public struct BoardRead: Sendable {
    let draw: Bool
    let backdoor: Bool
    let dry: Bool
    let scare: Bool

    init(hole: [Card], board: [Card]) {
        let all = hole + board
        let live = board.count < PokerRules.flopBoardCards + 2
        let suitCounts = Dictionary(grouping: all, by: \.suit).mapValues(\.count)
        let flushDraw =
            live && hole.contains { suitCounts[$0.suit] == PokerRules.cardsPerHand - 1 }
        draw = flushDraw || (live && Self.openStraightDraw(hole: hole, board: board))
        backdoor = board.count == PokerRules.flopBoardCards && hole.contains { suitCounts[$0.suit] == 3 }
        dry = !Self.isWetBoard(board)
        let boardSuits = Dictionary(grouping: board, by: \.suit).mapValues(\.count)
        if board.count > PokerRules.flopBoardCards, let newest = board.last {
            let earlier = board.dropLast()
            let overcard = newest.rank >= .queen && earlier.allSatisfy { $0.rank < newest.rank }
            let flushes = (boardSuits[newest.suit] ?? 0) >= 3
            let pairedTop = earlier.map(\.rank).max() == newest.rank
            let fourToStraight = Self.hasFourToStraight(board)
            scare = overcard || flushes || pairedTop || fourToStraight
        } else {
            scare = false
        }
    }

    /// True when the board carries real flush or straight draw texture (not dry rainbow or disconnected two-tone).
    public static func isWetBoard(_ board: [Card]) -> Bool {
        guard board.count >= PokerRules.flopBoardCards, board.count < PokerRules.riverBoardCards else {
            return false
        }
        let maxSuit = Dictionary(grouping: board, by: \.suit).values.map(\.count).max() ?? 0
        if maxSuit >= 3 { return true }
        var ranks = Set(board.map(\.rank.rawValue))
        if ranks.contains(Rank.ace.rawValue) { ranks.insert(Rank.two.rawValue - 1) }
        // Three or more distinct board ranks within any 5-rank straight window means real straight texture.
        let threeConnected = (Rank.two.rawValue - 1...Rank.ten.rawValue).contains { low in
            ranks.filter { (low..<(low + PokerRules.cardsPerHand)).contains($0) }.count >= 3
        }
        if threeConnected { return true }
        // Two-tone board with at least two closely connected cards (within 2 ranks, excluding bare A-2/A-3).
        if maxSuit == 2 {
            let sorted = board.map(\.rank.rawValue).sorted()
            for index in 0..<(sorted.count - 1) {
                let gap = sorted[index + 1] - sorted[index]
                if gap > 0 && gap <= 2 { return true }
            }
        }
        return false
    }

    private static func hasFourToStraight(_ board: [Card]) -> Bool {
        var ranks = Set(board.map(\.rank.rawValue))
        if ranks.contains(Rank.ace.rawValue) { ranks.insert(Rank.two.rawValue - 1) }
        return (Rank.two.rawValue - 1...Rank.ten.rawValue).contains { low in
            ranks.filter { (low..<(low + PokerRules.cardsPerHand)).contains($0) }.count >= 4
        }
    }

    /// Open-ended straight draw or double-gutshot (8+ outs) using at least one hole card, with no straight made yet.
    static func openStraightDraw(hole: [Card], board: [Card]) -> Bool {
        var ranks = Set((hole + board).map(\.rank.rawValue))
        if ranks.contains(Rank.ace.rawValue) { ranks.insert(Rank.two.rawValue - 1) }
        let mine = Set(hole.map(\.rank.rawValue))
        var mineExtended = mine
        if mineExtended.contains(Rank.ace.rawValue) { mineExtended.insert(Rank.two.rawValue - 1) }
        // First verify no straight is already made across any 5-rank window.
        for low in (Rank.two.rawValue - 1)...Rank.ten.rawValue {
            let window = Set(low..<(low + PokerRules.cardsPerHand))
            if ranks.intersection(window).count >= PokerRules.cardsPerHand { return false }
        }
        // Count distinct missing ranks that complete a straight using at least one hole card.
        var completingRanks = Set<Int>()
        for low in (Rank.two.rawValue - 1)...Rank.ten.rawValue {
            let window = Set(low..<(low + PokerRules.cardsPerHand))
            let held = ranks.intersection(window)
            if held.count == PokerRules.cardsPerHand - 1 && !held.intersection(mineExtended).isEmpty {
                for missing in window.subtracting(held) {
                    completingRanks.insert(missing == Rank.two.rawValue - 1 ? Rank.ace.rawValue : missing)
                }
            }
        }
        return completingRanks.count >= 2
    }
}

extension ProTuning {
    static let monster = 0.88
    static let valueLine = 0.57
    static let extraOpponent = 0.07
    static let thinValueDiscount = 0.06
    static let callingStation = 0.68
    static let someEquity = 0.3
    static let missed = 0.3
    static let drawBoost = 1.3
    static let scareBoost = 1.35
    static let valueRaise = 0.7
    static let callCushion = 0.0
    static let floatEquity = 0.22
    static let floatPrice = 0.3
    static let smallBet = 0.33
    static let quarterPot = 0.28
    /// Share of good (not very strong) hands a pro checks on the turn and river; research guardrail 5.
    static let protectChecks = 0.15
    static let halfPot = 0.5
    static let bigBet = 0.75
    static let turnOverbet = 1.1
    static let riverOverbet = 1.3
    static let minRaiseMultiple = 2.4
    static let raiseMultiple = 3.0
    static let raisePotShare = 0.75
    /// Less than this share of the pot left behind after a bet, and the bet becomes all-in.
    static let allInRemainder = 0.35
    static let shortStack = 0.6
}
