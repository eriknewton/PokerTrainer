import Foundation
import PokerCore

/// Named modal/lifecycle reasons that pause the decision countdown without cancelling the turn.
public enum TimerPauseReason: Hashable, Sendable {
    case chart, sizing, hint, leave, background
}

extension GameSession {
    /// Pauses the exact remaining deadline for a specific UI sheet or app background state.
    public func pauseTimer(for reason: TimerPauseReason) {
        guard !stopped else { return }
        if reason == .chart {
            guard handNumber > 0 else { return }
            chartPresented = true
        }
        let wasPaused = !timerPauseReasons.isEmpty
        timerPauseReasons.insert(reason)
        if !wasPaused {
            if let deadline {
                pausedTime = max(0, deadline - clock.now())
                timeRemaining = Int(ceil(pausedTime!))
                if settings.timer.rawValue > 0 {
                    timeRemainingFraction = min(1, max(0, pausedTime! / Double(settings.timer.rawValue)))
                }
                self.deadline = nil
            }
            timerTask?.cancel()
            timerTask = nil
        }
    }

    /// Resumes the countdown once no pause reasons remain.
    public func resumeTimer(for reason: TimerPauseReason) {
        if reason == .chart { chartPresented = false }
        guard timerPauseReasons.remove(reason) != nil else { return }
        guard timerPauseReasons.isEmpty else { return }
        if let pausedTime, isHumanTurn {
            deadline = clock.now() + pausedTime
            self.pausedTime = nil
            startTimerTask()
        }
    }

    /// Pauses the exact remaining deadline without interrupting an opponent's in-flight action.
    public func openChart() {
        pauseTimer(for: .chart)
    }
    /// Resumes the same decision; closing the sheet does not announce the turn again.
    public func closeChart() {
        resumeTimer(for: .chart)
    }
    private func startTimerTask() {
        let token = decisionID
        timerTask?.cancel()
        timerTask = Task { [weak self, clock] in
            while !Task.isCancelled {
                do { try await clock.sleep(Timing.timerTick) } catch { return }
                guard !Task.isCancelled, let self, token == self.decisionID, self.isHumanTurn, !self.isTimerPaused
                else { return }
                if await self.updateTimer() { return }
            }
        }
    }
    func cancelDecision() {
        decisionID += 1
        timerTask?.cancel()
        timerTask = nil
        adviceTask?.cancel()
        adviceTask = nil
        timeRemaining = nil
        timeRemainingFraction = nil
        deadline = nil
        pausedTime = nil
        advice = nil
        decisionSpot = nil
        previewCache = [:]
        coachRevealed = false
    }
    func beginHumanDecision() {
        cancelDecision()
        decisionStarted = clock.now()
        let token = decisionID
        sounds.humanTurn()
        if settings.timer != .off {
            timeRemaining = settings.timer.rawValue
            timeRemainingFraction = 1.0
            if isTimerPaused {
                pausedTime = Double(settings.timer.rawValue)
            } else {
                deadline = clock.now() + Double(settings.timer.rawValue)
                startTimerTask()
            }
        }
        prepareCoaching(token: token)
    }

    /// Updates against the injected clock, checking on expiry when possible and folding otherwise.
    @discardableResult public func updateTimer() async -> Bool {
        guard isHumanTurn, !isTimerPaused, !isRunning, let deadline else { return false }
        let exactRemaining = max(0, deadline - clock.now())
        let remaining = max(0, Int(ceil(exactRemaining)))
        if settings.timer.rawValue > 0 {
            timeRemainingFraction = min(1, exactRemaining / Double(settings.timer.rawValue))
        }
        if remaining != timeRemaining, (1...SoundBank.lowTimeSeconds).contains(remaining) { sounds.timerLow() }
        timeRemaining = remaining
        guard clock.now() >= deadline else { return false }
        let action: PlayerAction = humanLegalActions?.canCheck == true ? .check : .fold
        // Detach the timer's ownership before act cancels it, so its opponent run is not cancelled.
        timerTask = nil
        await act(action, timedOut: true)
        return true
    }
}
