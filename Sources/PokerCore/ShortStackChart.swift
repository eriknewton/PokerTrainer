/// Tournament short-stack play: with few big blinds left, a player who is first in goes all in or
/// folds, and a player facing an all-in calls only with the stronger hands the price allows.
/// The one source for both the table's bots (`RuleBasedPolicy.shortStackAction`) and the coach's
/// baseline (`CoachGrader.planAllInOrFold`): the two must never disagree about a hand.
/// Every share is an authored teaching judgment in the spirit of published all-in charts, not a solved
/// table: each is the fraction of all starting hands, strongest first by `ranking`.
public enum ShortStackChart {
    /// At or below this many big blinds a player who is first in goes all in or folds: a normal raise
    /// of two or three big blinds would already be a quarter of the chips, too many to fold afterwards.
    public static let allInOrFoldBigBlinds = 12.0
    /// At or below this many big blinds the coach states your stack in big blinds on every decision.
    public static let stackNoteBigBlinds = 20.0

    /// Where a player sits for the chart: fewer players behind means more hands to go all in with.
    public enum Seat: Int, CaseIterable, Sendable {
        case early, hijack, cutoff, button, smallBlind, headsUp
        /// The chart seat for a table position. Heads-up the button posts the small blind and faces
        /// one player, so it gets the widest column; the big blind facing callers plays like the button.
        public init(position: Position, playersLeft: Int) {
            if playersLeft <= TableRules.minimumSeats {
                self = .headsUp
                return
            }
            switch position {
            case .underTheGun, .underTheGunPlusOne, .underTheGunPlusTwo, .middle: self = .early
            case .hijack: self = .hijack
            case .cutoff: self = .cutoff
            case .button, .bigBlind: self = .button
            case .smallBlind: self = .smallBlind
            }
        }
    }

    /// One stack band of the all-in chart: the share of hands to go all in with from each seat.
    struct Band {
        /// The band covers stacks up to and including this many big blinds.
        let upTo: Double
        /// Indexed by `Seat.rawValue`: early, hijack, cutoff, button, small blind, heads-up.
        let shares: [Double]
    }
    /// Tighter from early seats, wider from the button and small blind, wider again as the stack
    /// shrinks, because the blinds take a bigger bite of a smaller stack each round.
    static let allInBands: [Band] = [
        Band(upTo: 5, shares: [0.22, 0.28, 0.36, 0.48, 0.62, 0.80]),
        Band(upTo: 8, shares: [0.14, 0.19, 0.26, 0.36, 0.48, 0.65]),
        Band(upTo: allInOrFoldBigBlinds, shares: [0.10, 0.14, 0.20, 0.28, 0.38, 0.55]),
    ]

    /// The share of starting hands to go all in with when nobody has raised; zero above the short-stack line.
    public static func allInShare(seat: Seat, bigBlinds: Double, width: Double = 1) -> Double {
        guard let band = allInBands.first(where: { bigBlinds <= $0.upTo }) else { return 0 }
        return min(1, band.shares[seat.rawValue] * width)
    }

    /// Whether this hand goes all in, first in with `bigBlinds` before the hand, from this seat.
    public static func goesAllIn(_ hand: HandClass, seat: Seat, bigBlinds: Double, width: Double = 1) -> Bool {
        percentile(hand) < allInShare(seat: seat, bigBlinds: bigBlinds, width: width)
    }

    /// One row of the calling chart: calls that cost at most this share of the caller's chips.
    struct CallBand {
        let costUpTo: Double
        let share: Double
    }
    /// Calling an all-in is tighter than going all in (the caller cannot win by the other player
    /// folding) and widens when the call is a small part of the caller's chips.
    static let callBands: [CallBand] = [
        CallBand(costUpTo: 0.15, share: 0.30),
        CallBand(costUpTo: 0.35, share: 0.20),
        CallBand(costUpTo: 0.60, share: 0.14),
        CallBand(costUpTo: 1.0, share: 0.10),
    ]
    /// A player going all in with this few big blinds does it with many hands, so calls widen by this much.
    static let shortAllInWidening = 1.5

    /// The share of starting hands that call an all-in costing `call` chips from a player with `chips`
    /// behind, against an all-in of `allInBigBlinds`.
    public static func callShare(call: Int, chips: Int, allInBigBlinds: Double, width: Double = 1) -> Double {
        guard chips > 0 else { return 0 }
        let cost = min(1, Double(call) / Double(chips))
        let base = callBands.first { cost <= $0.costUpTo }?.share ?? callBands[callBands.count - 1].share
        let widening = allInBigBlinds <= allInOrFoldBigBlinds ? shortAllInWidening : 1
        return min(1, base * widening * width)
    }

    public static func callsAllIn(
        _ hand: HandClass, call: Int, chips: Int, allInBigBlinds: Double, width: Double = 1
    ) -> Bool {
        percentile(hand) < callShare(call: call, chips: chips, allInBigBlinds: allInBigBlinds, width: width)
    }

    /// Share of all starting hands ranked stronger than this one for all-in play.
    public static func percentile(_ hand: HandClass) -> Double { ranking[hand, default: 1] }

    /// Starting hands ordered for all-in play. Unlike the ordering for playing after the flop, pairs and
    /// aces climb: all in, the hand is shown down with no more betting, so a small pair or an ace with a
    /// small partner wins often enough, and the straight-and-flush hands that need later streets fall.
    enum Score {
        static let pairBase = 14.0
        static let pairPerRank = 1.5
        static let lowCardWeight = 0.55
        static let suited = 1.5
        static let gapPenalty = 0.4
        static let maximumGap = 4.0
        static let ace = 3.0
    }
    static let ranking: [HandClass: Double] = {
        func score(_ hand: HandClass) -> Double {
            let high = Double(hand.high.rawValue)
            let low = Double(hand.low.rawValue)
            if hand.kind == .pair { return Score.pairBase + high * Score.pairPerRank }
            let gap = min(high - low - 1, Score.maximumGap)
            return high + low * Score.lowCardWeight + (hand.kind == .suited ? Score.suited : 0) - gap * Score.gapPenalty
                + (hand.high == .ace ? Score.ace : 0)
        }
        let ordered = HandClass.allCases.sorted {
            let left = score($0)
            let right = score($1)
            return left == right ? $0.description < $1.description : left > right
        }
        var count = 0
        var result: [HandClass: Double] = [:]
        for hand in ordered {
            result[hand] = Double(count) / Double(HandRange.totalCombinations)
            count += hand.combinationCount
        }
        return result
    }()
}

extension PlayerPersonality {
    /// How much wider (above 1) or tighter (below 1) than the chart this style goes all in and calls
    /// an all-in. Kept close to 1: a short stack leaves little room for style.
    public var shortStackWidth: (allIn: Double, call: Double) {
        switch self {
        case .cautious: (0.8, 0.8)
        case .solid, .trapper, .reader, .needler: (1, 1)
        case .callsALot: (1, 1.4)
        case .aggressive, .relentless: (1.2, 1)
        case .wild: (1.4, 1.3)
        case .bully: (1.3, 1)
        }
    }
}
