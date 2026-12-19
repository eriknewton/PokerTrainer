import Foundation
import PokerCore

extension GameSession {
    public var wagerRange: ClosedRange<Int>? { humanLegalActions?.betRange ?? humanLegalActions?.raiseRange }
    public var betChoices: [BetChoice] {
        guard let legal = humanLegalActions, let range = wagerRange else { return [] }
        func choice(_ label: String, _ amount: Double) -> BetChoice {
            let rounded = amount.rounded()
            // Compare before converting: Double(Int.max) rounds beyond Int's representable limit.
            if rounded >= Double(range.upperBound) { return .init(label: "All-in", amount: range.upperBound) }
            if rounded <= Double(range.lowerBound) { return .init(label: label, amount: range.lowerBound) }
            return .init(label: label, amount: Int(rounded))
        }
        let raw: [BetChoice]
        if legal.betRange != nil {
            raw = [
                choice("Third", Double(pot) / Timing.thirds), choice("Two thirds", Double(pot) * 2 / Timing.thirds),
                choice("Pot", Double(pot)),
            ]
        } else {
            let highest = seats.map(\.currentBet).max() ?? bigBlind
            let call = legal.callAmount ?? 0
            let potRaise = Double(seats[TableSettings.humanSeat].currentBet) + Double(call) + Double(pot) + Double(call)
            raw = [
                choice("Minimum", Double(range.lowerBound)), choice("2½ × bet", Double(highest) * Timing.raiseMultiple),
                choice("Pot", potRaise), choice("All-in", Double(range.upperBound)),
            ]
        }
        // Deduplicate clamped amounts so multiple chips never show or highlight the exact same total.
        var seen = Set<Int>()
        var unique: [BetChoice] = []
        for item in raw where seen.insert(item.amount).inserted {
            unique.append(item)
        }
        return unique
    }
    public func wagerAction(amount: Int) -> PlayerAction? {
        guard let range = wagerRange else { return nil }
        let clamped = min(range.upperBound, max(range.lowerBound, amount))
        return humanLegalActions?.betRange != nil ? .bet(clamped) : .raise(to: clamped)
    }
    public func startHand() async {
        guard !isRunning, !stopped, !chartPresented, !isTournamentOver else { return }
        cancelDecision()
        do {
            let startingStack = seats[TableSettings.humanSeat].stack
            try prepareTournamentHand()
            try engine.startHand(using: &generator)
            lastWager = nil
            lastWagerHands = nil
            preflopObservations = [:]
            flopObservations = [:]
            fastForward = false
            sounds.beginHand(
                stacks: engine.snapshot(for: TableSettings.humanSeat).seats.map(\.stack), bigBlind: bigBlind)
            handStartingStack = startingStack
            handReview = []
            handTactics = []
            shownCards = nil
            handNetResult = 0
            breakNote = nil
            result = ""
            winningCards = [:]
            review = nil
            reviewPresented = false
            errorMessage = nil
            refresh()
            mostRecentStartingHand = seats[TableSettings.humanSeat].cards
            await runUntilHuman()
        } catch { errorMessage = "Could not deal: \(error)" }
    }
    public func act(_ action: PlayerAction, timedOut: Bool = false) async {
        guard isHumanTurn, !chartPresented, !isRunning, humanLegalActions?.contains(action) == true else { return }
        guard timedOut || clock.now() - decisionStarted >= inputGuard else { return }
        // Fast path: when coaching is On request (and not revealed), folding never blocks the tap on
        // an in-flight equity estimate; the fold is graded asynchronously in the background.
        let asyncFoldGrading = action == .fold && coachLevel == .off && !coachRevealed && adviceTask != nil
        isRunning = true
        timerTask?.cancel()
        timerTask = nil
        let token = decisionID
        let pendingAdvice = adviceTask
        let pendingSpot = decisionSpot
        let pendingContext = decisionSpot.map { reviewContext($0) } ?? ""
        if !asyncFoldGrading {
            await pendingAdvice?.value
        }
        isRunning = false
        guard !stopped, token == decisionID else { return }
        // A chart opened during the pending calculation cancels the tap, preserving this decision.
        guard !chartPresented else { return }
        if asyncFoldGrading, let pendingSpot {
            // Detach the in-flight advice task from cancelDecision so it finishes grading in the background.
            adviceCoordinator.adviceTask = nil
            let previous = adviceCoordinator.backgroundGradeTask
            let fallbackSeed = generator.next()
            let opponents = settings.opponents
            let streetBettor = pendingSpot.bettorSeat
            let wager =
                pendingSpot.context.legalActions.callAmount != nil
                    && lastWager?.context.state == pendingSpot.context.state
                    && lastWager?.context.seat == streetBettor ? lastWager : nil
            let preflop = preflopObservations
            let wagerHands = wager == nil ? nil : lastWagerHands
            let read = playerRead
            let images = Dictionary(
                uniqueKeysWithValues: opponents.compactMap { o in image(for: o.id).map { (o.id, $0) } })
            let timed = timedOut || self.timedOut
            adviceCoordinator.backgroundGradeTask = Task { [weak self] in
                await previous?.value
                await pendingAdvice?.value
                guard let self, !self.stopped else { return }
                var spot = pendingSpot
                if spot.chanceToWin == nil, !spot.context.board.isEmpty {
                    let spotContext = spot.context
                    let computed = await Task.detached(priority: .utility) {
                        Self.calculateAdvice(
                            context: spotContext, opponents: opponents, bettorSeat: streetBettor,
                            wager: wager, preflopEvidence: preflop, wagerHands: wagerHands,
                            read: read, images: images, seed: fallbackSeed)
                    }.value
                    if let computed {
                        spot.chanceToWin = computed.equity
                        spot.estimatedOpponentCount = computed.opponentCount
                        spot.assumption = computed.assumption
                        spot.opponentHands =
                            spot.context.legalActions.callAmount == nil ? nil : computed.opponentHands
                    }
                }
                spot.timedOut = timed
                let grade = CoachGrader.grade(spot: spot, played: .fold)
                let item = DecisionReview(id: token, spot: spot, grade: grade, context: pendingContext)
                self.review = item
                self.handReview.append(item)
            }
        } else {
            makeReview(action, timedOut: timedOut)
        }
        cancelDecision()
        do {
            if engine.state == .preflop {
                preflopObservations[TableSettings.humanSeat] = try PolicyObservation(
                    context: engine.policyContext(), action: action)
            } else if engine.state == .flop {
                flopObservations[TableSettings.humanSeat] = try PolicyObservation(
                    context: engine.policyContext(), action: action)
            }
            try engine.apply(action, by: TableSettings.humanSeat)
            refresh()
            if engine.state == .complete {
                await finishHand()
                if coachLevel == .everyDecision { reviewPresented = true }
            } else if coachLevel == .everyDecision {
                reviewPresented = true
            } else {
                await runUntilHuman()
            }
        } catch { errorMessage = "Could not play that action: \(error)" }
    }
    public func continueAfterReview() async {
        // The button and interactive dismissal may both arrive for the same sheet.
        guard reviewPresented else { return }
        reviewPresented = false
        if !isComplete { await runUntilHuman() }
    }
    public func topUp() {
        guard needsTopUp else { return }
        do {
            try engine.topUpHuman()
            refresh()
        } catch { errorMessage = "Could not top up: \(error)" }
    }
    /// Permanently retires this session when leaving the table, invalidating all pending calculations.
    public func stop() {
        stopped = true
        playback.cancel()
        adviceCoordinator.cancelAll()
        cancelDecision()
        sounds.stop()
    }
}
