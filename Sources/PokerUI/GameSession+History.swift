import Foundation
import PokerCore

extension GameSession {
    public var handResultSentence: String {
        if handNetResult > 0 { return "You won \(handNetResult) chips this hand." }
        if handNetResult < 0 { return "You lost \(-handNetResult) chips this hand." }
        return "You broke even this hand."
    }
    /// Awaits any background fold-grading task before finalizing and recording the completed hand.
    func finishHand() async {
        if let pending = adviceCoordinator.backgroundGradeTask {
            await pending.value
            adviceCoordinator.backgroundGradeTask = nil
        }
        finish()
    }
    func finish() {
        guard isComplete, !stopped, recordedHandNumber != handNumber else { return }
        recordedHandNumber = handNumber
        cancelDecision()
        handNetResult = seats[TableSettings.humanSeat].stack - handStartingStack
        sessionNetChips += handNetResult
        updateBreakNote()
        var awards: [Int: Int] = [:]
        var best: [Int: [Card]] = [:]
        for event in engine.events {
            if case .potAwarded(_, let seat, let amount) = event { awards[seat, default: 0] += amount }
            if case .showdownHand(let seat, _, let cards) = event { best[seat] = cards }
        }
        winningCards = best.filter { awards[$0.key] != nil }
        showCards(awards: awards, showdown: !best.isEmpty)
        let parts = awards.keys.sorted().map { seat in
            let hand =
                best[seat].flatMap { try? HandEvaluator.evaluate($0) }.map {
                    " with \(Self.shortDescription($0).lowercased())"
                }
                ?? (shownCards?.seat == seat
                    ? " after everyone else folds, and shows the cards" : " after everyone else folds")
            return "\(seats[seat].name) \(seat == TableSettings.humanSeat ? "win" : "wins") \(awards[seat]!)\(hand)"
        }
        result = parts.joined(separator: "; ") + "."
        if let knockouts = recordKnockouts() { result += " " + knockouts }
        // Tournament hands are saved with their big blind and the seats dealt in: chips and seats there
        // do not mean what they mean at a cash table.
        let dealtIn = isTournament && handStartStacks.count == seats.count
        let seatsIn = dealtIn ? seats.indices.filter { handStartStacks[$0] > 0 } : nil
        // Graded whatever the coach setting, so history, Patterns and the chat coach always have them.
        let decisions = handReview.map(StoredDecision.init)
        let record = HandRecord(
            handNumber: handNumber, cards: mostRecentStartingHand,
            position: seats[TableSettings.humanSeat].position, board: board, netChips: handNetResult,
            result: result, opponents: settings.opponents.map { .init(name: $0.name, style: $0.styleLabel) },
            decisions: decisions, tournament: isTournament ? true : nil, bigBlind: bigBlind)
        historyStore?.append(
            record,
            ledger: LedgerHand(
                id: record.id, date: record.date,
                table: isTournament ? GameKind.tournamentTableName : settings.tableKind?.rawValue,
                startingStack: settings.startingStack, position: record.position, cards: record.cards,
                board: record.board, netChips: record.netChips, pot: awards.values.reduce(0, +),
                showdown: !best.isEmpty, winners: awards.keys.sorted(),
                opponents: settings.opponents.map { .init(seat: $0.id, name: $0.name, style: $0.styleLabel) },
                actions: ledgerActions,
                grades: decisions.map {
                    .init(street: $0.street, verdict: $0.verdict, rule: $0.rule, evLossBB: $0.solverAdvice?.evLossBB)
                },
                shown: shownCards, bigBlind: bigBlind, seatsIn: seatsIn))
        learnFromHand(position: record.position, seatsIn: seatsIn)
        if coachLevel == .afterHand, review != nil { reviewPresented = true }
    }
    /// Every betting action this hand. Seat numbers are the engine's, which count clockwise from you
    /// because you sit at seat 0; `LedgerHand` relies on that.
    private var ledgerActions: [LedgerHand.Action] {
        engine.events.compactMap { event in
            guard case .action(let seat, let street, let action, let paid, _) = event else { return nil }
            let kind: LedgerHand.Action.Kind
            switch action {
            case .fold: kind = .fold
            case .check: kind = .check
            case .call: kind = .call
            case .bet: kind = .bet
            case .raise: kind = .raise
            }
            return .init(seat: seat, street: street, kind: kind, paid: paid)
        }
    }
}
