import Foundation
import Observation
import PokerCore

/// Persisted progress and spaced-repetition mastery state for each drill.
struct DrillCount: Equatable, Sendable {
    var answered = 0
    var correct = 0
    var streak = 0
    /// Unix timestamp (seconds) when this drill is next due for review; 0 means due now / unscheduled.
    var nextReviewTimestamp = 0
    var label: String { "\(correct) of \(answered)" }
    var accuracy: Double { answered == 0 ? 0 : Double(correct) / Double(answered) }
    var masteryLabel: String {
        if answered == 0 { return "New" }
        if streak >= 5 && accuracy >= 0.8 { return "Solid" }
        if answered >= 5 && accuracy >= 0.65 { return "Practicing" }
        return "Learning"
    }
    func isDue(now: Date = Date()) -> Bool {
        answered > 0 && (nextReviewTimestamp == 0 || Int(now.timeIntervalSince1970) >= nextReviewTimestamp)
    }
    mutating func record(correct: Bool, now: Date = Date()) {
        answered += 1
        if correct {
            self.correct += 1
            streak += 1
            let days = Self.intervalDays(forStreak: streak)
            nextReviewTimestamp = Int(now.timeIntervalSince1970) + days * 86_400
        } else {
            streak = 0
            // Missed spots become due again after 1 hour.
            nextReviewTimestamp = Int(now.timeIntervalSince1970) + 3_600
        }
    }
    private static func intervalDays(forStreak streak: Int) -> Int {
        switch streak {
        case ...1: 1
        case 2: 2
        case 3: 4
        case 4: 7
        default: 14
        }
    }
}

/// Local drill totals and spaced-repetition schedule in the injected UserDefaults suite.
@MainActor @Observable final class DrillProgress {
    private static let keyPrefix = "PokerTrainer.drills.v1"
    @ObservationIgnored private let defaults: UserDefaults
    private var counts: [DrillKind: DrillCount]
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        counts = Dictionary(
            uniqueKeysWithValues: DrillKind.allCases.map { kind in
                let answered = max(0, defaults.integer(forKey: Self.key(kind, "answered")))
                let correct = min(answered, max(0, defaults.integer(forKey: Self.key(kind, "correct"))))
                let streak = max(0, defaults.integer(forKey: Self.key(kind, "streak")))
                let nextReview = max(0, defaults.integer(forKey: Self.key(kind, "nextReview")))
                return (
                    kind,
                    DrillCount(
                        answered: answered, correct: correct, streak: streak, nextReviewTimestamp: nextReview)
                )
            })
    }
    subscript(_ kind: DrillKind) -> DrillCount { counts[kind, default: DrillCount()] }
    func dueDrills(now: Date = Date()) -> [DrillKind] {
        DrillKind.allCases.filter { self[$0].isDue(now: now) }
    }
    func record(_ kind: DrillKind, correct: Bool, now: Date = Date()) {
        counts[kind, default: DrillCount()].record(correct: correct, now: now)
        save(kind)
    }
    func reset() {
        for kind in DrillKind.allCases {
            counts[kind] = DrillCount()
            save(kind)
        }
    }
    private static func key(_ kind: DrillKind, _ field: String) -> String { "\(keyPrefix).\(kind.rawValue).\(field)" }
    private func save(_ kind: DrillKind) {
        let count = self[kind]
        defaults.set(count.answered, forKey: Self.key(kind, "answered"))
        defaults.set(count.correct, forKey: Self.key(kind, "correct"))
        defaults.set(count.streak, forKey: Self.key(kind, "streak"))
        defaults.set(count.nextReviewTimestamp, forKey: Self.key(kind, "nextReview"))
    }
}

/// One visit's UI state. Duplicate taps and cancelled loads cannot alter the saved totals.
@MainActor @Observable final class DrillVisit {
    let kind: DrillKind
    private(set) var question: DrillQuestion?
    private(set) var answer: Int?
    private(set) var count = DrillCount()
    private(set) var questionNumber = 0
    private(set) var error: String?
    @ObservationIgnored private let engine: DrillEngine<SeededGenerator>
    @ObservationIgnored private let progress: DrillProgress
    init(
        kind: DrillKind, progress: DrillProgress, seed: UInt64 = UInt64.random(in: .min ... .max),
        mistakeHands: [HandRecord] = [], endgame: (any EndgameEngine)? = nil
    ) {
        self.kind = kind
        self.progress = progress
        engine = DrillEngine(random: SeededGenerator(seed: seed), mistakeHands: mistakeHands, endgame: endgame)
    }
    func load() async {
        guard question == nil else { return }
        let token = questionNumber
        do {
            let generated = try await engine.question(kind)
            guard !Task.isCancelled, token == questionNumber else { return }
            question = generated
            error = nil
        } catch is CancellationError {
            // Leaving a drill discards its pending result.
        } catch {
            guard !Task.isCancelled, token == questionNumber else { return }
            self.error = "Could not work out this hand. Please try again."
        }
    }
    func choose(_ choice: Int) {
        guard answer == nil, let question else { return }
        answer = choice
        let correct = question.accepts(choice)
        count.record(correct: correct)
        progress.record(kind, correct: correct)
    }
    func next() {
        guard answer != nil || error != nil else { return }
        question = nil
        answer = nil
        error = nil
        questionNumber += 1
    }
}
