import Foundation
import PokerCore

/// The coach's verdict saved independently of the grading engine.
public enum StoredVerdict: String, Codable, CaseIterable, Sendable {
    case wellPlayed = "Well played"
    case reasonable = "Reasonable"
    case costly = "Costly"

    init(_ verdict: CoachVerdict) {
        switch verdict {
        case .wellPlayed: self = .wellPlayed
        case .reasonable: self = .reasonable
        case .costly: self = .costly
        }
    }
}

/// Display values captured at a decision; opening history never runs the grader again.
public struct StoredDecision: Codable, Sendable, Identifiable, Equatable {
    /// One comparison row, including the original tags and played-action emphasis.
    public struct Option: Codable, Sendable, Equatable {
        public var label: String
        public var tags: [String]
        public var isPlayedAction: Bool
    }
    /// The title and explanation shown in one coach panel.
    public struct Recommendation: Codable, Sendable, Equatable {
        public var title: String
        public var reason: String
    }
    public var id: Int
    public var street: String
    public var cards: [Card]
    public var board: [Card]
    public var context: String
    public var headline: String
    public var verdict: StoredVerdict
    public var strength: String
    public var baseline: Recommendation
    public var opponentName: String
    public var adjustment: Recommendation
    public var options: [Option]
    public var lesson: String
    public var chanceToWin: Double?
    public var assumption: String
    public var why: [String]?
    public var whatWouldChangeIt: String?
    public var rule: CoachRule?
    public var repeatsBaseline: Bool?
    public var solverAdvice: SolverSpotAdvice?

    /// Applies the shared honesty bounds to text saved by older app versions.
    public func chanceSafe(_ text: String) -> String {
        guard let chanceToWin, chanceToWin < ChanceWording.lowerBound || chanceToWin > ChanceWording.upperBound else {
            return text
        }
        let original = ChanceWording.percent(chanceToWin)
        let bounded = ChanceWording.chance(chanceToWin)
        return text.replacingOccurrences(of: "about " + original, with: bounded)
            .replacingOccurrences(of: "Your " + original + " chance", with: "Your " + bounded + " chance")
            .replacingOccurrences(of: "chance to win is " + original, with: "chance to win is " + bounded)
            .replacingOccurrences(of: "wins " + original, with: "wins " + bounded)
    }

    public init(_ review: DecisionReview) {
        id = review.id
        street = review.street
        cards = review.cards
        board = review.board
        context = review.context
        headline = review.grade.headline
        verdict = StoredVerdict(review.grade.verdict)
        strength = review.grade.strength
        baseline = .init(title: review.grade.baseline.title, reason: review.grade.baseline.reason)
        opponentName = review.grade.opponentName
        adjustment = .init(title: review.grade.adjustment.title, reason: review.grade.adjustment.reason)
        options = review.grade.options.map {
            .init(label: $0.option.label, tags: $0.tags, isPlayedAction: $0.isPlayedAction)
        }
        why = review.grade.why
        whatWouldChangeIt = review.grade.whatWouldChangeIt
        rule = review.grade.rule
        repeatsBaseline = review.grade.repeatsBaseline
        solverAdvice = review.grade.solverAdvice
        lesson = review.grade.lesson
        chanceToWin = review.grade.chanceToWin
        assumption = review.grade.assumption
    }
}

/// A finished hand's public result and original coaching, stored only on this device.
public struct HandRecord: Codable, Sendable, Identifiable, Equatable {
    /// An opponent's displayed identity and style at this table, without private cards.
    public struct Opponent: Codable, Sendable, Equatable {
        public let name: String
        public let style: String
        public init(name: String, style: String) {
            self.name = name
            self.style = style
        }
    }
    public let id: UUID
    public let date: Date
    public let handNumber: Int
    public let cards: [Card]
    public let position: Position
    public let board: [Card]
    public let netChips: Int
    public let result: String
    public let opponents: [Opponent]
    public let decisions: [StoredDecision]
    /// True for a tournament hand; nil for cash-game hands and every hand saved before tournaments.
    public let tournament: Bool?
    /// The hand's big blind; nil for hands saved before it was recorded, which were all played at 2.
    public let bigBlind: Int?
    /// Tournament chips are not cash chips: they never count toward the bankroll or the net result.
    /// Must match `LedgerHand.isTournament` in HandLedger.swift.
    public var isTournament: Bool { tournament == true }

    public init(
        id: UUID = UUID(), date: Date = Date(), handNumber: Int, cards: [Card], position: Position,
        board: [Card], netChips: Int, result: String, opponents: [Opponent], decisions: [StoredDecision],
        tournament: Bool? = nil, bigBlind: Int? = nil
    ) {
        self.id = id
        self.date = date
        self.handNumber = handNumber
        self.cards = cards
        self.position = position
        self.board = board
        self.netChips = netChips
        self.result = result
        self.opponents = opponents
        self.decisions = decisions
        self.tournament = tournament
        self.bigBlind = bigBlind
    }
    public var netLabel: String {
        if netChips > 0 { return "Won \(netChips)" }
        if netChips < 0 { return "Lost \(netChips.magnitude)" }
        return "Even"
    }
    public var spokenLabel: String {
        let counts = StoredVerdict.allCases.compactMap { verdict -> String? in
            let count = decisions.filter { $0.verdict == verdict }.count
            guard count > 0 else { return nil }
            return
                "\(count == 1 ? "one" : String(count)) \(verdict.rawValue.lowercased()) \(count == 1 ? "decision" : "decisions")"
        }
        let result = netChips == 0 ? "even" : netLabel.lowercased() + " chips"
        return (cards.map(\.spokenLabel) + [position.rawValue.lowercased(), result] + counts).joined(separator: ", ")
    }
}

/// Counts of rated decisions for one habit; older decisions without rules are excluded.
public struct HabitScore: Sendable, Equatable {
    public static let minimumGradedDecisions = 8
    public let habit: CoachHabit
    public let graded: Int
    public let sound: Int
    public let topCostlyRule: CoachRule?
    public var costly: Int { graded - sound }
    public var hasEnoughDecisions: Bool { graded >= Self.minimumGradedDecisions }
    public var soundShare: Double { graded == 0 ? 0 : Double(sound) / Double(graded) }
    public var countLabel: String { hasEnoughDecisions ? "\(sound) of \(graded)" : "Not enough hands yet" }
    public var spokenLabel: String {
        "\(habit.title), " + (hasEnoughDecisions ? "\(countLabel) decisions sound" : countLabel)
    }

    init(habit: CoachHabit, decisions: [StoredDecision]) {
        self.habit = habit
        let rated = decisions.filter { $0.rule?.habit == habit }
        graded = rated.count
        sound = rated.filter { $0.verdict != .costly }.count
        let counts = Dictionary(grouping: rated.filter { $0.verdict == .costly }, by: \.rule)
        // Iterating the declared order and replacing only for a higher count preserves ties.
        var top: CoachRule?
        var highestCount = 0
        for rule in CoachRule.allCases where rule.habit == habit {
            let count = counts[rule]?.count ?? 0
            if count > highestCount {
                top = rule
                highestCount = count
            }
        }
        topCostlyRule = top
    }
}

/// Pure totals and habit counts for the retained hands, with stable focus selection.
public struct HistorySummary: Sendable, Equatable {
    public let handsPlayed: Int
    public let netChips: Int
    public let wellPlayed: Int
    public let reasonable: Int
    public let costly: Int
    public let habits: [HabitScore]
    public let focus: HabitScore?
    public var netLabel: String {
        if netChips > 0 { return "Up \(netChips) chips" }
        if netChips < 0 { return "Down \(netChips.magnitude) chips" }
        return "Even"
    }
    public var hasEnoughDecisions: Bool { habits.contains(where: \.hasEnoughDecisions) }
    public var habitMessage: String {
        if !hasEnoughDecisions { return "Play more hands with the coach on to see your habits." }
        if let focus { return "Work on: \(focus.habit.title)" }
        return "Nothing costly in these hands."
    }
    public static let habitCaption = "Counts the decisions the coach rated in the hands kept here."

    public init(records: [HandRecord]) {
        handsPlayed = records.count
        // Cash chips only: tournament chips are a different currency and would swamp the total.
        netChips = records.filter { !$0.isTournament }.reduce(0) { $0 + $1.netChips }
        let decisions = records.flatMap(\.decisions)
        wellPlayed = decisions.filter { $0.verdict == .wellPlayed }.count
        reasonable = decisions.filter { $0.verdict == .reasonable }.count
        costly = decisions.filter { $0.verdict == .costly }.count
        habits = CoachHabit.allCases.map { HabitScore(habit: $0, decisions: decisions) }
        var selected: HabitScore?
        for score in habits where score.hasEnoughDecisions && score.costly > 0 {
            if let current = selected {
                // Cross multiplication compares the exact fractions without floating-point ties.
                let left = score.sound * current.graded
                let right = current.sound * score.graded
                if left < right || (left == right && score.costly > current.costly) { selected = score }
            } else {
                selected = score
            }
        }
        focus = selected
    }
    public func count(_ verdict: StoredVerdict) -> Int {
        switch verdict {
        case .wellPlayed: wellPlayed
        case .reasonable: reasonable
        case .costly: costly
        }
    }
}
