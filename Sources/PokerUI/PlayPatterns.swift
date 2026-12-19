import Foundation
import PokerCore

/// Pure long-term patterns over the lasting ledger: running average, where chips are won and lost,
/// how hands are entered before the flop, and which coach lessons keep costing chips.
public struct PlayPatterns: Sendable, Equatable {
    /// The running average covers this many most recent hands at each point.
    public static let averageWindow = 100
    /// The coach trend covers this many most recent graded decisions at each point.
    public static let gradeWindow = 50
    /// A pot this many big blinds or larger is a big pot.
    public static let bigPotBigBlinds = 50
    public static var bigPotChips: Int { bigPotBigBlinds * TableSettings.bigBlind }
    /// Charts draw at most this many points so years of hands stay quick to draw.
    public static let chartPoints = 150
    /// A lesson needs this many graded decisions in both the recent and earlier windows to show a trend.
    public static let trendWindow = 100
    /// A change of at least this many costly decisions per 100 graded counts as a real change.
    public static let trendThresholdPer100 = 2.0
    public static let leakCount = 5
    /// Fewer chances than this and a seat's rate is too noisy to show.
    public static let minimumChances = 10
    /// Seats in the order a hand is played before the flop, so the list reads around the table.
    public static let seatOrder: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind, .bigBlind]

    public struct Point: Sendable, Equatable, Identifiable {
        public let index: Int
        public let value: Double
        public var id: Int { index }
    }
    public struct Tally: Sendable, Equatable {
        public var count = 0
        public var net = 0
        public var perHand: Double { count == 0 ? 0 : Double(net) / Double(count) }
    }
    public struct SeatLine: Sendable, Equatable, Identifiable {
        public let position: Position
        public let tally: Tally
        public var id: Position { position }
    }
    public struct OpponentLine: Sendable, Equatable, Identifiable {
        public let seat: Int
        public let name: String
        /// Hands this player won chips in, and your result in those hands.
        public let tally: Tally
        public var id: Int { seat }
    }
    public enum Trend: String, Sendable {
        case improving = "Improving"
        case steady = "Steady"
        case worse = "Getting worse"
    }
    public struct LeakLine: Sendable, Equatable, Identifiable {
        public let rule: CoachRule
        public let costly: Int
        public let opportunities: Int
        public let totalEVLossBB: Double
        public let trend: Trend?
        public var costlyRate: Double { opportunities == 0 ? 0 : Double(costly) / Double(opportunities) }
        public var id: CoachRule { rule }
        public init(
            rule: CoachRule, costly: Int, opportunities: Int = 0, totalEVLossBB: Double = 0, trend: Trend?
        ) {
            self.rule = rule
            self.costly = costly
            self.opportunities = opportunities
            self.totalEVLossBB = totalEVLossBB
            self.trend = trend
        }
    }
    public struct OpeningLine: Sendable, Equatable, Identifiable {
        public let position: Position
        /// Hands where nobody had called or raised before you acted.
        public let chances: Int
        public let raised: Int
        /// The share of all starting hands standard play raises from this seat.
        public let standardShare: Double
        public var share: Double { chances == 0 ? 0 : Double(raised) / Double(chances) }
        public var id: Position { position }
    }
    public struct FacingRaise: Sendable, Equatable {
        public var chances = 0
        public var called = 0
        public var raised = 0
        public var folded: Int { chances - called - raised }
    }

    public let hands: Int
    public let net: Int
    public let firstDate: Date?
    public let running: [Point]
    /// Average over the newest `averageWindow` hands, and over every hand before them.
    public let recentPerHand: Double?
    public let earlierPerHand: Double?
    /// Winrate in big blinds per 100 hands, normalized by each hand's recorded big blind.
    public let bbPer100: Double
    public let recentBBPer100: Double?
    public let earlierBBPer100: Double?
    public let seats: [SeatLine]
    public let smallPots: Tally
    public let bigPots: Tally
    /// Big pots you lost to one player, split by whether that player acted after you after the flop.
    public let bigLossesToLaterSeat: Tally
    public let bigLossesToEarlierSeat: Tally
    public let opponents: [OpponentLine]
    public let gradedDecisions: Int
    public let costlyShare: Double
    public let costlyTrend: [Point]
    public let leaks: [LeakLine]
    /// Hands with recorded actions; the opening and facing-a-raise counts use only these.
    public let trackedHands: Int
    public let openings: [OpeningLine]
    public let facingRaise: FacingRaise
    public let showdowns: Int
    public let showdownWins: Int

    public var perHand: Double { hands == 0 ? 0 : Double(net) / Double(hands) }

    /// Patterns for one table, or every table when `table` is nil.
    /// Tournament hands count only toward the coach's grades: their chips and blinds are a different
    /// scale, and short stacks play all in or fold, so every measure in chips, seats or first raises
    /// leaves them out. (The pros' read on you still learns from them; see `GameSession.read(from:)`.)
    public init(ledger: [LedgerHand], table: TableKind?) {
        let chosen = ledger.filter { table == nil || $0.tableKind == table }.sorted { $0.date < $1.date }
        let hands = chosen.filter { !$0.isTournament }
        self.hands = hands.count
        net = hands.reduce(0) { $0 + $1.netChips }
        firstDate = hands.first?.date
        let results = hands.map { Double($0.netChips) }
        let bbResults = hands.map {
            Double($0.netChips) / Double(max(1, $0.bigBlind ?? TableSettings.bigBlind)) * 100.0
        }
        bbPer100 = Self.mean(bbResults[...])
        running = Self.rolling(results, window: Self.averageWindow)
        if hands.count > Self.averageWindow {
            let split = hands.count - Self.averageWindow
            recentPerHand = Self.mean(results[split...])
            earlierPerHand = Self.mean(results[..<split])
            recentBBPer100 = Self.mean(bbResults[split...])
            earlierBBPer100 = Self.mean(bbResults[..<split])
        } else {
            recentPerHand = nil
            earlierPerHand = nil
            recentBBPer100 = nil
            earlierBBPer100 = nil
        }
        var bySeat: [Position: Tally] = [:]
        var small = Tally()
        var big = Tally()
        var later = Tally()
        var earlier = Tally()
        var byOpponent: [Int: Tally] = [:]
        var names: [Int: String] = [:]
        var showdowns = 0
        var showdownWins = 0
        for hand in hands {
            let handBigPot = Self.bigPotBigBlinds * max(1, hand.bigBlind ?? TableSettings.bigBlind)
            bySeat[hand.position, default: .init()].add(hand.netChips)
            if hand.pot >= handBigPot { big.add(hand.netChips) } else { small.add(hand.netChips) }
            for opponent in hand.opponents { names[opponent.seat] = opponent.name }
            for winner in hand.winners where winner != TableSettings.humanSeat {
                byOpponent[winner, default: .init()].add(hand.netChips)
            }
            if hand.showdown {
                showdowns += 1
                if hand.winners.contains(TableSettings.humanSeat) { showdownWins += 1 }
            }
            if hand.pot >= handBigPot, hand.netChips < 0, hand.winners.count == 1,
                let winner = hand.winners.first, winner != TableSettings.humanSeat
            {
                if Self.actsAfter(seat: winner, you: hand.position) {
                    later.add(hand.netChips)
                } else {
                    earlier.add(hand.netChips)
                }
            }
        }
        seats = Self.seatOrder.map { .init(position: $0, tally: bySeat[$0] ?? .init()) }
        smallPots = small
        bigPots = big
        bigLossesToLaterSeat = later
        bigLossesToEarlierSeat = earlier
        opponents = byOpponent.keys.sorted().map {
            .init(seat: $0, name: names[$0] ?? "Seat \($0)", tally: byOpponent[$0]!)
        }
        .sorted { $0.tally.net < $1.tally.net }
        self.showdowns = showdowns
        self.showdownWins = showdownWins

        let grades = chosen.flatMap(\.grades)
        gradedDecisions = grades.count
        let costlyFlags = grades.map { $0.verdict == .costly ? 1.0 : 0.0 }
        costlyShare = grades.isEmpty ? 0 : Self.mean(costlyFlags[...])
        costlyTrend = Self.rolling(costlyFlags, window: Self.gradeWindow)
        leaks = Self.leaks(grades)

        let tracked = hands.filter { $0.actions != nil }
        trackedHands = tracked.count
        var opens: [Position: (chances: Int, raised: Int)] = [:]
        var facing = FacingRaise()
        for hand in tracked {
            guard let actions = hand.actions else { continue }
            let preflop = actions.filter { $0.street == .preflop }
            guard let mine = preflop.firstIndex(where: { $0.seat == TableSettings.humanSeat }) else { continue }
            let before = preflop[..<mine]
            let first = preflop[mine].kind
            if before.contains(where: { $0.kind == .raise || $0.kind == .bet }) {
                facing.chances += 1
                if first == .call { facing.called += 1 }
                if first == .raise || first == .bet { facing.raised += 1 }
            } else if !before.contains(where: { $0.kind == .call }), hand.position != .bigBlind {
                opens[hand.position, default: (0, 0)].chances += 1
                if first == .raise || first == .bet { opens[hand.position, default: (0, 0)].raised += 1 }
            }
        }
        let percentScale = 100.0
        openings = Self.seatOrder.filter { $0 != .bigBlind }.map { position in
            let count = opens[position] ?? (0, 0)
            return .init(
                position: position, chances: count.chances, raised: count.raised,
                standardShare: StandardRanges.opening(for: position).percentage / percentScale)
        }
        facingRaise = facing
    }

    /// Whether the player `seat` places clockwise from you acts after you once the flop is dealt.
    /// After the flop the small blind acts first and the button last.
    static func actsAfter(seat: Int, you position: Position) -> Bool {
        let order = Position.ordered(count: TableRules.trainerSeats)
        guard let yours = order.firstIndex(of: position) else { return false }
        let theirs = (yours + seat) % order.count
        // Index 0 is the button; shifting by one puts the small blind first and the button last.
        let afterFlop = { (index: Int) in (index + order.count - 1) % order.count }
        return afterFlop(theirs) > afterFlop(yours)
    }

    private static func leaks(_ grades: [LedgerHand.Grade]) -> [LeakLine] {
        let perHundred = 100.0
        let costly = grades.filter { $0.verdict == .costly }
        let counts = Dictionary(grouping: costly.compactMap(\.rule), by: { $0 }).mapValues(\.count)
        let opportunities = Dictionary(grouping: grades.compactMap(\.rule), by: { $0 }).mapValues(\.count)
        var evLossByRule: [CoachRule: Double] = [:]
        for grade in grades {
            if let rule = grade.rule, let loss = grade.evLossBB, loss > 0 {
                evLossByRule[rule, default: 0] += loss
            }
        }
        let hasEVData = evLossByRule.values.contains { $0 > 0 }
        let hasTrend = grades.count >= 2 * trendWindow
        let recent = grades.suffix(trendWindow)
        let older = grades.dropLast(trendWindow)
        func rate(_ rule: CoachRule, _ slice: some Collection<LedgerHand.Grade>) -> Double {
            Double(slice.filter { $0.verdict == .costly && $0.rule == rule }.count) / Double(slice.count) * perHundred
        }
        // Rank by total solver EV lost (when available), then costly count, then declared rule order.
        return CoachRule.allCases.filter { counts[$0] != nil }
            .sorted { left, right in
                if hasEVData {
                    let leftEV = evLossByRule[left, default: 0]
                    let rightEV = evLossByRule[right, default: 0]
                    if abs(leftEV - rightEV) > 0.05 { return leftEV > rightEV }
                }
                return counts[left]! > counts[right]!
            }
            .prefix(leakCount)
            .map { rule in
                var trend: Trend?
                if hasTrend {
                    let change = rate(rule, recent) - rate(rule, older)
                    trend =
                        change <= -trendThresholdPer100 ? .improving : change >= trendThresholdPer100 ? .worse : .steady
                }
                return LeakLine(
                    rule: rule, costly: counts[rule]!, opportunities: opportunities[rule] ?? counts[rule]!,
                    totalEVLossBB: evLossByRule[rule, default: 0], trend: trend)
            }
    }

    /// A line starts once a quarter of its window is in: averages over fewer values swing far enough
    /// to set the chart's scale and flatten everything after them.
    static let windowFractionBeforeLine = 4
    /// Average of the newest `window` values at each index (fewer at the start), thinned to at most
    /// `chartPoints` points. Indices count from 1 so they read as "hand 1", "hand 2".
    static func rolling(_ values: [Double], window: Int) -> [Point] {
        guard !values.isEmpty else { return [] }
        let first = min(max(1, window / windowFractionBeforeLine), values.count)
        var sums: [Double] = []
        sums.reserveCapacity(values.count + 1)
        sums.append(0)
        for value in values { sums.append(sums.last! + value) }
        let stride = max(1, Int((Double(values.count) / Double(chartPoints)).rounded(.up)))
        var indices = Array(Swift.stride(from: values.count, through: first, by: -stride).reversed())
        if indices.first != first { indices.insert(first, at: 0) }
        return indices.map { end in
            let start = max(0, end - window)
            return Point(index: end, value: (sums[end] - sums[start]) / Double(end - start))
        }
    }

    private static func mean(_ values: ArraySlice<Double>) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}

extension PlayPatterns.Tally {
    mutating func add(_ chips: Int) {
        count += 1
        net += chips
    }
}
