import Foundation
import Observation
import PokerCore

/// Owns the table's opponent-playback task lifecycle and fast-forward state.
@MainActor @Observable final class TablePlaybackController {
    @ObservationIgnored var runTask: Task<Void, Never>?
    var fastForward = false

    func beginHand() {
        fastForward = false
    }

    func cancel() {
        runTask?.cancel()
        runTask = nil
    }
}

/// Owns asynchronous equity advice, background fold grading, solver EV checks, and preview caching.
@MainActor final class AdviceCoordinator {
    var decisionID = 0
    var adviceTask: Task<Void, Never>?
    var solverReviewTask: Task<Void, Never>?
    var backgroundGradeTask: Task<Void, Never>?
    var previewCache: [String: CoachGrade] = [:]

    func cancelDecision() {
        decisionID += 1
        adviceTask?.cancel()
        adviceTask = nil
        previewCache = [:]
    }

    func cancelAll() {
        cancelDecision()
        solverReviewTask?.cancel()
        solverReviewTask = nil
        backgroundGradeTask?.cancel()
        backgroundGradeTask = nil
    }
}

/// Owns opponent memory across the sitting: recency-decayed PlayerRead, shown bluffs, and street observations.
@MainActor @Observable final class ProMemoryTracker {
    @ObservationIgnored var playerRead = PlayerRead()
    @ObservationIgnored var lastShown: [Int: (hand: Int, kind: ShownHand)] = [:]
    @ObservationIgnored var preflopObservations: [Int: PolicyObservation] = [:]
    @ObservationIgnored var flopObservations: [Int: PolicyObservation] = [:]
    @ObservationIgnored var lastWager: PolicyObservation?
    @ObservationIgnored var lastWagerHands: [WeightedCombination]?
    var handTactics: [TacticNote] = []
    var shownCards: LedgerHand.Shown?

    func beginHand() {
        lastWager = nil
        lastWagerHands = nil
        preflopObservations = [:]
        flopObservations = [:]
        handTactics = []
        shownCards = nil
    }

    func image(for seat: Int, atHand handNumber: Int) -> ShownHand? {
        lastShown[seat].flatMap { handNumber - $0.hand <= ImageTuning.window ? $0.kind : nil }
    }
}

/// Owns tournament-specific elimination tracking and payout results.
@MainActor @Observable final class TournamentController {
    @ObservationIgnored var handStartStacks: [Int] = []
    var places: [Int: Int] = [:]
    var result: TournamentResult?

    var isOver: Bool { result != nil }
}
