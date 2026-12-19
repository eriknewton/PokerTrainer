import Foundation

/// What a sharp regular has learned about one player from hands played against them: how often they
/// do each thing when they get the chance. Built only from actions every player at the table saw,
/// never from cards that were not shown.
public struct PlayerRead: Sendable, Equatable {
    /// Default half-life (in hands) for recency decay when building a live table read.
    public static let defaultHalfLife = 200.0

    /// How often something happened out of the chances it had to happen, with optional recency decay.
    public struct Rate: Sendable, Equatable {
        public var chances = 0
        public var hits = 0
        public var weightedChances: Double = 0
        public var weightedHits: Double = 0
        public init(chances: Int = 0, hits: Int = 0, weightedChances: Double? = nil, weightedHits: Double? = nil) {
            self.chances = chances
            self.hits = hits
            self.weightedChances = weightedChances ?? Double(chances)
            self.weightedHits = weightedHits ?? Double(hits)
        }
        public var share: Double? {
            if weightedChances > 0 { return weightedHits / weightedChances }
            return chances == 0 ? nil : Double(hits) / Double(chances)
        }
        /// The share, once there are enough chances to trust it.
        public func share(minimum: Int) -> Double? { chances >= minimum ? share : nil }
        mutating func record(_ hit: Bool) {
            chances += 1
            weightedChances += 1
            if hit {
                hits += 1
                weightedHits += 1
            }
        }
        mutating func decay(by factor: Double) {
            weightedChances *= factor
            weightedHits *= factor
        }
        public static func == (lhs: Rate, rhs: Rate) -> Bool {
            lhs.chances == rhs.chances && lhs.hits == rhs.hits
        }
    }

    public var hands = 0
    /// Puts chips in before the flop by choice (calls or raises; checking the big blind does not count).
    public var playsHand = Rate()
    /// Raises before the flop.
    public var raisesFirst = Rate()
    /// Folds after raising and then facing a reraise.
    public var foldsToReraise = Rate()
    /// Reraises when someone has made the only raise before them.
    public var reraises = Rate()
    /// Folds a blind to a raise from a late seat when nobody else has come in.
    public var foldsBlindToSteal = Rate()
    /// Folds to a bet on the flop, the turn and the river.
    public var foldsToFlopBet = Rate()
    public var foldsToTurnBet = Rate()
    public var foldsToRiverBet = Rate()
    /// Calls (not raises) when facing a bet on the flop, turn, and river.
    public var callsToFlopBet = Rate()
    public var callsToTurnBet = Rate()
    public var callsToRiverBet = Rate()
    /// Folds after betting and then being raised.
    public var foldsToRaise = Rate()
    /// Bets the flop after raising before the flop, when nobody has bet yet.
    public var followsUp = Rate()
    /// Checks and then raises a bet on the same street.
    public var checkRaises = Rate()
    /// River folds in the hands soon after a pro showed you a bluff (`ImageTuning.window` hands).
    public var foldsToRiverBetAfterShownBluff = Rate()
    /// How many times a pro has shown you a bluff.
    public var shownBluffs = 0
    /// Hands since the last shown bluff; nil before the first.
    var handsSinceShownBluff: Int?

    /// Whether you call more on the river after a pro shows you a bluff (research note, P27). Nil until
    /// there are enough shown bluffs and river bets after them to judge.
    public var respondsToShownBluffs: Bool? {
        let after = foldsToRiverBetAfterShownBluff
        let otherChances = foldsToRiverBet.chances - after.chances
        guard shownBluffs >= ImageTuning.minimumShownBluffs,
            after.chances >= ImageTuning.minimumRiverChancesAfterShow, otherChances > 0, let afterShare = after.share
        else { return nil }
        let otherShare = Double(foldsToRiverBet.hits - after.hits) / Double(otherChances)
        return otherShare - afterShare >= ImageTuning.reactionDrop
    }

    /// Calls (excluding raises) when facing a bet across all streets.
    public var callsDown: Rate {
        let all = [callsToFlopBet, callsToTurnBet, callsToRiverBet]
        let chances = all.reduce(0) { $0 + $1.chances }
        if chances > 0 {
            return Rate(
                chances: chances, hits: all.reduce(0) { $0 + $1.hits },
                weightedChances: all.reduce(0) { $0 + $1.weightedChances },
                weightedHits: all.reduce(0) { $0 + $1.weightedHits })
        }
        // Fallback if a test populated folds directly without replaying hands.
        let folds = [foldsToFlopBet, foldsToTurnBet, foldsToRiverBet]
        let foldChances = folds.reduce(0) { $0 + $1.chances }
        let wChances = folds.reduce(0) { $0 + $1.weightedChances }
        return Rate(
            chances: foldChances, hits: foldChances - folds.reduce(0) { $0 + $1.hits },
            weightedChances: wChances, weightedHits: max(0, wChances - folds.reduce(0) { $0 + $1.weightedHits }))
    }

    public init() {}

    /// One watched hand: the watched player's seat and seat name, and every action in order.
    public struct Hand: Sendable {
        public let seat: Int
        public let position: Position
        public let seatCount: Int
        public let actions: [LineAction]
        /// A pro showed the watched player a bluff when this hand ended.
        public let shownBluff: Bool
        /// The seats dealt in, when some were not (a tournament with players out); nil means all
        /// `seatCount` seats played. Positions are counted among these seats only.
        public let seatsIn: [Int]?
        public init(
            seat: Int, position: Position, seatCount: Int, actions: [LineAction], shownBluff: Bool = false,
            seatsIn: [Int]? = nil
        ) {
            self.seat = seat
            self.position = position
            self.seatCount = seatCount
            self.actions = actions
            self.shownBluff = shownBluff
            self.seatsIn = seatsIn
        }

        /// The seat name of another seat, counted clockwise from the watched player among the seats dealt in.
        func position(of other: Int) -> Position {
            let ring = (seatsIn ?? Array(0..<seatCount)).sorted()
            guard let me = ring.firstIndex(of: seat), let them = ring.firstIndex(of: other) else { return position }
            let order = Position.ordered(count: ring.count)
            let mine = order.firstIndex(of: position) ?? 0
            return order[(mine + (them - me + ring.count) % ring.count) % order.count]
        }
    }

    public init(hands: [Hand], halfLife: Double? = nil) {
        let factor = halfLife.map { $0 > 0 ? pow(0.5, 1.0 / $0) : 1.0 }
        for hand in hands {
            if let factor { applyDecay(factor) }
            add(hand)
        }
    }

    public mutating func applyDecay(_ factor: Double) {
        playsHand.decay(by: factor)
        raisesFirst.decay(by: factor)
        foldsToReraise.decay(by: factor)
        reraises.decay(by: factor)
        foldsBlindToSteal.decay(by: factor)
        foldsToFlopBet.decay(by: factor)
        foldsToTurnBet.decay(by: factor)
        foldsToRiverBet.decay(by: factor)
        callsToFlopBet.decay(by: factor)
        callsToTurnBet.decay(by: factor)
        callsToRiverBet.decay(by: factor)
        foldsToRaise.decay(by: factor)
        followsUp.decay(by: factor)
        checkRaises.decay(by: factor)
        foldsToRiverBetAfterShownBluff.decay(by: factor)
    }

    public mutating func add(_ hand: Hand) {
        let afterShow = handsSinceShownBluff.map { $0 < ImageTuning.window } ?? false
        if hand.shownBluff {
            shownBluffs += 1
            handsSinceShownBluff = 0
        } else if let count = handsSinceShownBluff {
            handsSinceShownBluff = count + 1
        }
        let me = hand.seat
        guard hand.actions.contains(where: { $0.seat == me }) else { return }
        hands += 1
        let preflop = hand.actions.filter { $0.street == .preflop }
        let mine = preflop.filter { $0.seat == me }
        let chose = mine.contains { [.call, .raise].contains($0.action.kind) }
        playsHand.record(chose)
        raisesFirst.record(mine.contains { $0.action.kind == .raise })
        readReraise(preflop, me: me)
        if let mineFirst = preflop.firstIndex(where: { $0.seat == me }),
            preflop[..<mineFirst].filter(\.isAggressive).count == 1
        {
            reraises.record(preflop[mineFirst].isAggressive)
        }
        readSteal(preflop, hand: hand)
        let lastRaiser = preflop.last { $0.isAggressive }?.seat
        for street in [HandState.flop, .turn, .river] {
            readStreet(
                hand.actions.filter { $0.street == street }, street: street, me: me, opener: lastRaiser,
                afterShow: afterShow)
        }
    }

    private mutating func readReraise(_ preflop: [LineAction], me: Int) {
        guard let raised = preflop.firstIndex(where: { $0.seat == me && $0.isAggressive }),
            let reraise = preflop[(raised + 1)...].firstIndex(where: { $0.seat != me && $0.isAggressive }),
            let answer = preflop[(reraise + 1)...].first(where: { $0.seat == me })
        else { return }
        foldsToReraise.record(answer.action == .fold)
    }

    private mutating func readSteal(_ preflop: [LineAction], hand: Hand) {
        guard [.smallBlind, .bigBlind].contains(hand.position),
            let first = preflop.first(where: { $0.action != .fold }), first.seat != hand.seat, first.isAggressive,
            [.cutoff, .button, .smallBlind].contains(hand.position(of: first.seat)),
            let answer = preflop.first(where: { $0.seat == hand.seat }),
            preflop.firstIndex(of: answer)! > preflop.firstIndex(of: first)!,
            // Only one raise before the answer: a reraise in between is a different spot.
            preflop[..<preflop.firstIndex(of: answer)!].filter(\.isAggressive).count == 1
        else { return }
        foldsBlindToSteal.record(answer.action == .fold)
    }

    private mutating func readStreet(
        _ actions: [LineAction], street: HandState, me: Int, opener: Int?, afterShow: Bool
    ) {
        guard !actions.isEmpty else { return }
        var betSeen = false
        var iBet = false
        var iChecked = false
        var answeredBet = false
        var answeredRaise = false
        for action in actions {
            if action.seat == me {
                if !betSeen {
                    if opener == me && street == .flop { followsUp.record(action.isAggressive) }
                    if action.action == .check { iChecked = true }
                    if action.isAggressive { iBet = true }
                } else if iBet && !answeredRaise {
                    answeredRaise = true
                    foldsToRaise.record(action.action == .fold)
                } else if !answeredBet && !iBet {
                    answeredBet = true
                    let folded = action.action == .fold
                    let called = action.action == .call
                    switch street {
                    case .flop:
                        foldsToFlopBet.record(folded)
                        callsToFlopBet.record(called)
                    case .turn:
                        foldsToTurnBet.record(folded)
                        callsToTurnBet.record(called)
                    default:
                        foldsToRiverBet.record(folded)
                        callsToRiverBet.record(called)
                        if afterShow { foldsToRiverBetAfterShownBluff.record(folded) }
                    }
                    if iChecked { checkRaises.record(action.isAggressive) }
                }
                if action.isAggressive { iBet = true }
            } else if action.isAggressive {
                betSeen = true
            }
        }
    }
}

extension PlayerAction {
    /// The action's kind without its amount.
    public var kind: PlayerActionKind {
        switch self {
        case .fold: .fold
        case .check: .check
        case .call: .call
        case .bet: .bet
        case .raise: .raise
        }
    }
}

public enum PlayerActionKind: Sendable, Equatable { case fold, check, call, bet, raise }
