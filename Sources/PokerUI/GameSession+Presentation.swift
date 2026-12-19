import Foundation
import PokerCore

extension GameSession {
    public var chartModel: TableChartModel {
        TableChartModel(
            position: seats[TableSettings.humanSeat].position, cards: seats[TableSettings.humanSeat].cards,
            opener: engine.events.compactMap { event -> Position? in
                if case .action(let actor, .preflop, .raise, _, _) = event { return seats[actor].position }
                return nil
            }.first)
    }
    public var board: [Card] { snapshot.board }
    /// Your outs after the flop or the turn, from your cards and the board only.
    public var heroOuts: HandOuts? { HandOuts.count(hero: seats[TableSettings.humanSeat].cards, board: board) }
    public var pot: Int { snapshot.potTotal }
    public var dealerSeat: Int { snapshot.button }
    public var actingSeat: Int? { snapshot.actingSeat }
    public var isHumanTurn: Bool { actingSeat == TableSettings.humanSeat && !stopped && !reviewPresented }
    public var isComplete: Bool { snapshot.state == .complete && handNumber > 0 }
    /// Cash game only: a tournament has no buying back in.
    public var needsTopUp: Bool { !isTournament && isComplete && seats[TableSettings.humanSeat].stack == 0 }
    func refresh() {
        sounds.consume(engine.events)
        snapshot = engine.snapshot(for: TableSettings.humanSeat)
        handNumber = engine.handNumber
        lastActingOpponent =
            engine.events.reversed().compactMap { event -> Int? in
                if case .action(let actor, let street, _, _, _) = event,
                    actor != TableSettings.humanSeat, street == snapshot.state
                {
                    return actor
                }
                return nil
            }.first
        humanLegalActions = engine.actingSeat == TableSettings.humanSeat ? engine.legalActions : nil
        // At the end of a hand, a revealed seat shows what it held instead of its last bet.
        var shown: [Int: String] = [:]
        if snapshot.state == .complete {
            for event in engine.events {
                if case .showdownHand(let seat, _, let best) = event, let value = try? HandEvaluator.evaluate(best) {
                    // The seat label is one short line; the full wording is in the result sentence below.
                    // A long description ("A full house, fives full of queens") falls back to the category.
                    let full = Self.shortDescription(value)
                    let text =
                        full.count <= Timing.seatLabelCharacters
                        ? full : value.describe().components(separatedBy: ", ")[0]
                    shown[seat] = text.prefix(1).uppercased() + text.dropFirst()
                }
            }
        }
        if snapshot.state == .complete, let show = shownCards { shown[show.seat] = "Shows" }
        seats = snapshot.seats.enumerated().map { index, seat in
            let last =
                shown[index] ?? engine.events.reversed().compactMap { event -> String? in
                    if case .action(let actor, let street, let action, let paid, _) = event,
                        actor == index, street == snapshot.state || snapshot.state == .complete
                    {
                        return Self.actionText(action, paid: paid)
                    }
                    return nil
                }.first ?? ""
            return SessionSeat(
                id: index, name: seat.displayName, stack: seat.stack, position: seat.position,
                personalityLabel: settings.opponents.first { $0.id == index }?.styleLabel ?? "You",
                folded: seat.folded, isAllIn: seat.isAllIn, currentBet: seat.streetBet, lastAction: last,
                cards: shownCards?.seat == index && snapshot.state == .complete ? shownCards!.cards : seat.holeCards,
                isOut: seat.isOut)
        }
    }
    nonisolated static func shortDescription(_ value: HandValue) -> String {
        // describe() is "Category, ranks, kickers"; keep the first two parts and phrase them for a sentence.
        let parts = value.describe().components(separatedBy: ", ")
        let detail = parts.count > 1 ? parts[1].lowercased() : ""
        switch value.category {
        case .highCard: return "\(detail) high"
        case .onePair: return "a pair of \(detail)"
        case .threeOfAKind: return "three \(detail)"
        case .fourOfAKind: return "four \(detail)"
        case .twoPair: return "two pair, \(detail)"
        case .straight, .flush, .fullHouse, .straightFlush: return "a \(parts[0].lowercased()), \(detail)"
        }
    }
    nonisolated static func actionText(_ action: PlayerAction, paid: Int) -> String {
        switch action {
        case .fold: "Folds"
        case .check: "Checked"
        case .call: "Calls \(paid)"
        case .bet(let amount): "Bets \(amount)"
        case .raise(let amount): "Raises to \(amount)"
        }
    }
}
