import Foundation
import PokerCore

/// One pressure move a pro used on you this hand, for the note after the hand.
public struct TacticNote: Sendable, Equatable, Identifiable {
    public let seat: Int
    public let name: String
    public let street: HandState
    public let tactic: PressureTactic
    public var id: String { "\(seat)-\(street)-\(tactic.rawValue)" }
}

extension GameSession {
    /// The read the pros are using on you right now (shown with the moves after a hand).
    public var proRead: PlayerRead { playerRead }

    /// What the pros know about you: hands from your ledger with recency decay (~200-hand half-life),
    /// preferring cash vs. tournament context once enough hands in that mode exist.
    static func read(from ledger: [LedgerHand], isTournament: Bool? = nil) -> PlayerRead {
        let relevant: [LedgerHand]
        if let isTournament {
            let scoped = ledger.filter { $0.isTournament == isTournament }
            relevant = scoped.count >= 20 ? scoped : ledger
        } else {
            relevant = ledger
        }
        return PlayerRead(hands: relevant.compactMap(\.readHand), halfLife: PlayerRead.defaultHalfLife)
    }

    /// The policy that plays a seat. Every style gets the read on you; only the pros use it.
    func policy(for opponent: OpponentSettings) -> RuleBasedPolicy {
        RuleBasedPolicy(
            personality: opponent.personality, skill: opponent.skill, read: playerRead, target: TableSettings.humanSeat,
            image: image(for: opponent.id))
    }

    /// What a seat last showed you, while it still shapes that seat's play (`ImageTuning.window` hands).
    /// The table's policy and the coach's guess at that seat's hands both use this, so they agree.
    func image(for seat: Int) -> ShownHand? {
        lastShown[seat].flatMap { handNumber - $0.hand <= ImageTuning.window ? $0.kind : nil }
    }

    /// When a pro wins a pot you folded to its bet, it may show you its cards on purpose (a bluff, or a
    /// very strong hand) to change how you play it next. Never after a showdown, never with a medium hand.
    func showCards(awards: [Int: Int], showdown: Bool) {
        guard !showdown, awards.count == 1, let winner = awards.keys.first, winner != TableSettings.humanSeat,
            let opponent = settings.opponents.first(where: { $0.id == winner }), opponent.personality.isPro,
            youFolded(to: winner)
        else { return }
        let hole = engine.snapshot(for: winner).seats[winner].holeCards
        guard let kind = policy(for: opponent).showsCards(hole: hole, board: board, using: &generator) else { return }
        let show = LedgerHand.Shown(seat: winner, cards: hole, kind: kind)
        shownCards = show
        lastShown[winner] = (handNumber, kind)
        if let index = seats.firstIndex(where: { $0.id == winner }) {
            seats[index].cards = hole
            seats[index].lastAction = "Shows"
        }
        let street = LineAction.line(from: engine.events).last?.street ?? .preflop
        let note = TacticNote(
            seat: winner, name: seats[winner].name, street: street, tactic: kind == .bluff ? .showBluff : .showStrength)
        if !handTactics.contains(note) { handTactics.append(note) }
    }

    /// Whether you folded this hand to a bet or raise from `seat`.
    private func youFolded(to seat: Int) -> Bool {
        let line = LineAction.line(from: engine.events)
        guard let fold = line.lastIndex(where: { $0.seat == TableSettings.humanSeat && $0.action == .fold }) else {
            return false
        }
        return line[..<fold].last(where: \.isAggressive)?.seat == seat
    }

    /// Adds the hand just finished to what the pros know, so they keep learning within a sitting.
    /// Tournament hands count too: what you do is the same lesson whatever the blinds.
    func learnFromHand(position: Position, seatsIn: [Int]? = nil) {
        playerRead.add(
            PlayerRead.Hand(
                seat: TableSettings.humanSeat, position: position, seatCount: TableRules.trainerSeats,
                actions: LineAction.line(from: engine.events), shownBluff: shownCards?.kind == .bluff,
                seatsIn: seatsIn))
    }

    /// Records a pro's move when it was made while you were still in the hand.
    func noteTactic(_ tactic: PressureTactic?, by seat: Int, street: HandState) {
        guard let tactic, !engine.snapshot(for: TableSettings.humanSeat).seats[TableSettings.humanSeat].folded
        else { return }
        let note = TacticNote(seat: seat, name: seats[seat].name, street: street, tactic: tactic)
        if !handTactics.contains(note) { handTactics.append(note) }
    }
}

extension LedgerHand {
    /// This hand as a regular would have watched it, or nil for hands saved before actions were kept.
    var readHand: PlayerRead.Hand? {
        guard let actions else { return nil }
        return PlayerRead.Hand(
            seat: TableSettings.humanSeat, position: position, seatCount: opponents.count + 1,
            actions: actions.map { action in
                let played: PlayerAction
                switch action.kind {
                case .fold: played = .fold
                case .check: played = .check
                case .call: played = .call
                case .bet: played = .bet(action.paid)
                case .raise: played = .raise(to: action.paid)
                }
                return LineAction(seat: action.seat, street: action.street, action: played, paid: action.paid)
            }, shownBluff: shown?.kind == .bluff, seatsIn: seatsIn)
    }
}
