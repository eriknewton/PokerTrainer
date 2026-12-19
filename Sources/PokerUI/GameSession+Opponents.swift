import Foundation
import PokerCore

extension GameSession {
    func runUntilHuman() async {
        guard !isRunning, !stopped, !reviewPresented else { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRunning = true
            defer {
                self.isRunning = false
                self.playback.runTask = nil
            }
            do {
                while self.engine.state != .complete && !self.stopped {
                    try Task.checkCancellation()
                    if self.engine.actingSeat == TableSettings.humanSeat {
                        self.beginHumanDecision()
                        return
                    }
                    if let actor = self.engine.actingSeat {
                        guard try await self.playOpponentTurn(actor) else { return }
                    } else {
                        if !self.fastForward, self.boardPause > 0 { try await self.clock.sleep(self.boardPause) }
                        guard !self.stopped else { return }
                        try Task.checkCancellation()
                        try self.engine.advance()
                    }
                    self.refresh()
                }
                if !self.stopped { await self.finishHand() }
            } catch is CancellationError {
                // A dismissed table must not take another action.
            } catch {
                self.errorMessage = "The hand paused: \(error)"
            }
        }
        playback.runTask = task
        await task.value
    }

    private func playOpponentTurn(_ actor: Int) async throws -> Bool {
        // Preserve the existing no-engine pacing, including cancellation before RNG use.
        if !fastForward, endgame == nil, actionPause > 0 { try await clock.sleep(actionPause) }
        guard !stopped else { return false }
        let started = clock.now()
        let context = try engine.policyContext()
        let opponent = settings.opponents.first { $0.id == actor }!
        let seed = generator.next()
        let native = endgame
        let history = EndgameHistory(events: engine.events)
        let preflop = preflopObservations
        let flop = flopObservations
        var policies = Dictionary(uniqueKeysWithValues: settings.opponents.map { ($0.id, policy(for: $0)) })
        policies[TableSettings.humanSeat] = RuleBasedPolicy(personality: .solid, skill: .strong)
        let models = policies
        let policy = policy(for: opponent)
        let (decision, attempt) = await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                var random = SeededGenerator(seed: seed)
                let attempt = EndgameDecision.attempt(
                    engine: native, context: context, policy: policy,
                    policies: models, preflop: preflop, flop: flop, history: history, using: &random)
                // A failed calculation must cost strength, never correctness. Failed attempts
                // preserve this generator, including failures after a tentative action draw.
                if let choice = attempt.choice { return (PolicyDecision(action: choice.action), attempt) }
                return (policy.decide(in: context, using: &random), attempt)
            }.value
        } onCancel: {
            native?.cancel()
        }
        let action = decision.action
        let remainingPause = (fastForward || endgame == nil) ? 0 : actionPause - (clock.now() - started)
        if remainingPause > 0 { try await clock.sleep(remainingPause) }
        guard !stopped else { return false }
        try Task.checkCancellation()
        longestEndgameSolveSeconds = max(longestEndgameSolveSeconds, attempt.longestSolveSeconds)
        if attempt.choice != nil {
            endgameDecisions += 1
        } else if attempt.qualified {
            endgameFallbacks += 1
        }
        noteTactic(decision.tactic, by: actor, street: context.state)
        let observation = try PolicyObservation(context: context, action: action)
        if context.state == .preflop { preflopObservations[actor] = observation }
        if context.state == .flop { flopObservations[actor] = observation }
        switch action {
        case .bet, .raise:
            lastWager = observation
            lastWagerHands = attempt.choice?.hands
        default: break
        }
        try engine.apply(action, by: actor)
        return true
    }
}
