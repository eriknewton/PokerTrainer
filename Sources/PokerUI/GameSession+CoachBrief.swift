import Foundation
import PokerCore

extension GameSession {
    /// A plain-text picture of the table for the chat coach, built from the game's own analysis so the
    /// model explains these numbers instead of working out its own.
    ///
    /// Invariant: it holds only what the player can see. Opponents' cards appear only once the
    /// showdown has revealed them, because `seats` comes from the engine's snapshot for your seat.
    public var tableBrief: String {
        var lines: [String] = []
        let kind = settings.tableKind
        let styles = Set(settings.opponents.map(\.personality))
        var table = "Table: \(kind?.rawValue ?? "Custom") table, blinds \(smallBlind)/\(bigBlind)"
        table += ", everyone started with \(settings.startingStack) chips. Hand \(handNumber)."
        if isTournament {
            table +=
                " This is a tournament: no buying back in, blinds rise every \(TournamentRules.handsPerLevel) hands (now level \(levelNumber)), \(playersLeft) of \(seats.count) players left, the top \(TournamentRules.placesPaid) places are paid."
        }
        lines.append(table)
        if styles.count == 1, let style = styles.first {
            lines.append("Every opponent here plays the same way: \(Self.styleDescription(style))")
        }
        let you = seats[TableSettings.humanSeat]
        let depth = settings.coachDepth
        var streetLine =
            "Street: \(Self.streetName(snapshot.state)). Pot: \(pot). Board: "
            + (board.isEmpty ? "no cards yet." : board.map(\.spokenLabel).joined(separator: ", ") + ".")
        if pot > 0 {
            let activeStacks = seats.filter { !$0.folded && !$0.isOut }.map(\.stack)
            let effective = min(you.stack, activeStacks.filter { $0 > 0 }.max() ?? you.stack)
            let spr = Double(effective) / Double(pot)
            if depth == .plainEnglish {
                streetLine += String(format: " Effective stack is about %.1f times the pot.", spr)
            } else {
                streetLine += String(format: " SPR: %.1f.", spr)
            }
        }
        if !board.isEmpty {
            let wet = BoardRead.isWetBoard(board)
            streetLine += wet ? " Board texture: wet with draws." : " Board texture: dry with few draws."
        }
        lines.append(streetLine)
        var mine = "You: \(you.positionName.lowercased()) seat, \(you.stack) chips behind"
        if !you.cards.isEmpty { mine += ", holding " + you.cards.map(\.spokenLabel).joined(separator: " and ") }
        if let value = try? HandEvaluator.evaluate(you.cards + board), !board.isEmpty {
            mine += ". Your best hand right now: \(Self.shortDescription(value))"
        }
        lines.append(mine + (you.folded ? ". You have folded." : "."))
        if !you.folded, let outs = heroOuts {
            // The same count the table panel shows, so the chat coach quotes it rather than recounting.
            if outs.outs == 0 {
                lines.append("Your outs: none; no unseen card makes your hand a stronger kind of hand.")
            } else {
                var line = "Your outs (unseen cards that make your hand a stronger kind of hand): \(outs.outs), "
                line += outs.groups.map { "\($0.cards.count) for \($0.phrase) (\($0.which))" }.joined(separator: ", ")
                line += ". Chance one comes on the next card: \(ChanceWording.percent(outs.nextCard))"
                if let byRiver = outs.byRiver { line += "; by the river: \(ChanceWording.percent(byRiver))" }
                line += ". An out improves your hand but is not a sure win."
                lines.append(line)
            }
        }

        lines.append("Other players, clockwise from you:")
        let youPosition = you.position
        for seat in seats where seat.id != TableSettings.humanSeat {
            // An out seat's position is a placeholder; say only that the player is gone.
            if seat.isOut {
                lines.append("- \(seat.name): out of the tournament")
                continue
            }
            let style = settings.opponents.first { $0.id == seat.id }
            var line = "- \(seat.name): \(seat.positionName.lowercased()) seat, \(seat.stack) chips"
            if let style, styles.count > 1 {
                line += ", style \(style.styleLabel) (\(Self.styleDescription(style.personality)))"
            }
            if seat.folded {
                line += ", folded"
            } else {
                if seat.isAllIn { line += ", all-in" }
                if seat.currentBet > 0 { line += ", \(seat.currentBet) in front of them this round" }
                line +=
                    CoachNotes.actsAfterFlop(seat.position, after: youPosition)
                    ? ", acts after you after the flop" : ", acts before you after the flop"
            }
            if !seat.cards.isEmpty { line += ", showed " + seat.cards.map(\.spokenLabel).joined(separator: " and ") }
            lines.append(line)
        }

        let actions = actionLog
        if !actions.isEmpty { lines.append("This hand so far: " + actions.joined(separator: "; ") + ".") }
        lines += decisionLines
        for (index, decision) in handReview.enumerated() {
            let grade = decision.grade
            var line = "Graded decision \(index + 1) this hand: \(grade.headline), graded \(grade.verdict.rawValue)."
            line += " Rule of thumb: \(grade.rule.title)"
            if !grade.why.isEmpty { line += " Why: " + grade.why.joined(separator: " ") }
            line += " Standard play: \(grade.baseline.title). \(grade.baseline.reason)"
            if let solver = grade.solverAdvice {
                if depth == .plainEnglish {
                    if solver.evLossBB >= 0.25 {
                        line += String(
                            format: " Best alternative (%@) saves about %.1f big blinds on average.",
                            solver.bestActionLabel, solver.evLossBB)
                    }
                } else {
                    line += String(
                        format: " Solver check: best %@ (%.0f%%), played %.0f%%, EV loss %.2f BB.",
                        solver.bestActionLabel, solver.bestFrequency * 100, solver.playedFrequency * 100,
                        solver.evLossBB)
                }
            }
            lines.append(line)
        }
        if let historyStore, !historyStore.ledger.isEmpty {
            let patterns = historyStore.patterns(for: nil)
            if let topLeak = patterns.leaks.first, topLeak.costly >= 3 {
                lines.append("Your most common long-term mistake to watch: \(topLeak.rule.title)")
            }
        }
        if isComplete, !handTactics.isEmpty {
            // Named only once the hand is over, as on screen; never whether the move was a bluff.
            lines.append(
                "Pressure moves the pros used on you this hand: "
                    + handTactics.map {
                        "\($0.name), \(Self.streetName($0.street)): \($0.tactic.title) (\($0.tactic.whatItIs))"
                    }
                    .joined(separator: "; "))
        }
        if isComplete, !result.isEmpty { lines.append("Result: \(result)") }
        return lines.joined(separator: "\n")
    }

    /// Every betting action this hand, oldest first, named by street.
    private var actionLog: [String] {
        var log: [String] = []
        var street: HandState?
        for event in handEvents {
            guard case .action(let seat, let actionStreet, let action, let paid, _) = event else { continue }
            var entry = ""
            if actionStreet != street {
                let name = Self.streetName(actionStreet)
                entry = name.prefix(1).uppercased() + name.dropFirst() + ": "
                street = actionStreet
            }
            let name = seat == TableSettings.humanSeat ? "you" : seats[seat].name
            log.append(entry + name + " " + Self.actionText(action, paid: paid).lowercased())
        }
        return log
    }

    /// The decision in front of you, with the coach's chance, price and grade for each choice.
    private var decisionLines: [String] {
        guard isHumanTurn, let legal = humanLegalActions else { return [] }
        var lines: [String] = []
        var choices: [String] = []
        if legal.canCheck { choices.append("check") }
        if legal.callAmount != nil { choices.append("fold, call \(legal.callAmount!)") }
        if let range = legal.betRange { choices.append("bet \(range.lowerBound) to \(range.upperBound)") }
        if let range = legal.raiseRange { choices.append("raise to \(range.lowerBound) to \(range.upperBound)") }
        lines.append("It is your turn. You can " + choices.joined(separator: ", ") + ".")
        if let advice {
            var odds = "Your chance to win: \(ChanceWording.estimate(advice.equity)). \(advice.assumption)"
            if legal.callAmount != nil {
                odds += " Price to call: \(ChanceWording.percent(advice.price)) of the pot after calling."
            }
            lines.append(odds + " " + advice.verdict)
        }
        if let spot = decisionSpot {
            let notes = CoachNotes.make(spot: spot)
            if !notes.isEmpty { lines.append("Coach notes: " + notes.joined(separator: "; ") + ".") }
            let graded = CoachGrader.previewOptions(spot: spot)
            if let first = graded.first?.grade {
                lines.append("Coach's standard play: \(first.baseline.title). \(first.baseline.reason)")
                if !first.repeatsBaseline {
                    lines.append(
                        "Against \(first.opponentName): \(first.adjustment.title). \(first.adjustment.reason)")
                }
                lines.append(
                    "Coach's grade for each choice: "
                        + graded.map { "\($0.label): \($0.grade.verdict.rawValue)" }.joined(separator: "; ") + ".")
                if !board.isEmpty, let comparison = CoachExplanation.comparison(spot) {
                    lines.append("Hand comparison: \(comparison.aheadSentence) \(comparison.behindSentence)")
                }
            } else {
                lines.append("The coach is still working out the chance to win for this decision.")
            }
        }
        return lines
    }

    nonisolated static func styleDescription(_ personality: PlayerPersonality) -> String {
        // The solid description in PokerCore names the jargon the chat coach is told not to use.
        personality == .solid
            ? "Plays a sound, standard game: good starting hands for the seat, compares chance to win with the price, and uses acting last."
            : personality.description
    }

    nonisolated static func streetName(_ state: HandState) -> String {
        switch state {
        case .preflop: "before the flop"
        case .flop: "the flop"
        case .turn: "the turn"
        case .river: "the river"
        case .showdown, .complete: "hand over"
        }
    }
}
