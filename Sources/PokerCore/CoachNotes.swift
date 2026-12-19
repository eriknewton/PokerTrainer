/// Facts an experienced player would notice at the start of a decision, stated without saying what
/// to do: where you sit relative to the others, what the board allows, and how big the pot has grown.
/// Rule-based and instant, so they cost nothing to show on every decision. Each is a short fragment;
/// the table joins them into one line, because the buttons must stay on screen without scrolling.
public enum CoachNotes {
    /// At most this many notes, so they stay a glance rather than a lecture.
    public static let maximum = 3
    /// A pot this many big blinds or larger is called a big pot.
    public static let bigPotBigBlinds = 50
    /// Starts the pot note, so a panel that already shows the pot can leave it out.
    public static let bigPotPrefix = "Big pot:"
    /// Two raises before the flop: the hands still in are usually very strong.
    public static let manyRaises = 2
    /// Seats in the order they act after the flop: the small blind first, the button last.
    /// Must stay the one source of acting order: the table's order-of-play badges use it too.
    public static let afterFlopOrder: [Position] = [
        .smallBlind, .bigBlind, .underTheGun, .underTheGunPlusOne, .underTheGunPlusTwo, .middle, .hijack, .cutoff,
        .button,
    ]
    /// Seats in the order they act before the flop: the big blind last.
    public static let beforeFlopOrder: [Position] = [
        .underTheGun, .underTheGunPlusOne, .underTheGunPlusTwo, .middle, .hijack, .cutoff, .button, .smallBlind,
        .bigBlind,
    ]

    public static func make(spot: CoachSpot) -> [String] {
        var notes: [String] = []
        // Tournament notes come first: in a tournament the stack in big blinds and the paid places
        // decide more than anything else on the table.
        if let stack = stackNote(spot.context) { notes.append(stack) }
        if spot.context.tournament, TournamentRules.isBubble(playersLeft: spot.context.playersLeft) {
            notes.append(bubbleNote)
        }
        // Then, so it is rarely the note cut off: the habit of yours a pro is pressing right now.
        if let habit = spot.read?.pressedHabit(in: spot) { notes.append(habit.note) }
        if let position = positionNote(spot) { notes.append(position) }
        if let board = boardNote(spot.context.board) { notes.append(board) }
        if let pot = potNote(spot) { notes.append(pot) }
        return Array(notes.prefix(maximum))
    }

    /// Said on the bubble, when one more player out means every player left is paid.
    public static let bubbleNote = "One more out and everyone left is paid"

    /// "You have 9 big blinds" in a tournament once the stack is short enough for it to matter. Before
    /// the flop it counts the chips you started the hand with, the same count the coach's plan uses.
    static func stackNote(_ context: PolicyContext) -> String? {
        guard context.tournament else { return nil }
        let bigBlinds =
            context.board.isEmpty
            ? context.stackInBigBlinds : Double(context.seats[context.seat].stack) / Double(context.bigBlind)
        guard bigBlinds <= ShortStackChart.stackNoteBigBlinds else { return nil }
        return "You have \(CoachGrader.bigBlindsText(bigBlinds))"
    }

    /// Whether `other` acts after `you` once the flop is dealt.
    public static func actsAfterFlop(_ other: Position, after you: Position) -> Bool {
        (afterFlopOrder.firstIndex(of: other) ?? 0) > (afterFlopOrder.firstIndex(of: you) ?? 0)
    }

    private static func positionNote(_ spot: CoachSpot) -> String? {
        let context = spot.context
        let you = context.seats[context.seat].position
        let behind = spot.opponents.filter { actsAfterFlop($0.position, after: you) }
        if context.board.isEmpty {
            if spot.preflopRaiseCount == 0 {
                // Nobody has raised: the question is how many players still get to act on this round.
                let mine = beforeFlopOrder.firstIndex(of: you) ?? 0
                let toAct = spot.opponents.filter { (beforeFlopOrder.firstIndex(of: $0.position) ?? 0) > mine }.count
                if toAct == 0 { return nil }
                return toAct == 1 ? "1 player acts after you" : "\(toAct) players act after you"
            }
            guard let raiser = spot.opponents.first(where: { $0.seat == spot.firstPreflopRaiser }) else { return nil }
            return actsAfterFlop(raiser.position, after: you)
                ? "\(raiser.name) raised and will act after you"
                : "\(raiser.name) raised; you will act after \(raiser.name)"
        }
        switch behind.count {
        case 0: return "You act last"
        case 1: return "\(behind[0].name) acts after you"
        case 2: return "\(behind[0].name) and \(behind[1].name) act after you"
        default: return "\(behind.count) players act after you"
        }
    }

    /// The strongest thing the board itself makes possible, said once.
    static func boardNote(_ board: [Card]) -> String? {
        guard board.count >= PokerRules.flopBoardCards else { return nil }
        let suits = Dictionary(grouping: board, by: \.suit).mapValues(\.count)
        if let (suit, count) = suits.max(by: { $0.value < $1.value }), count >= PokerRules.flopBoardCards {
            let name = suitName(suit)
            if count >= PokerRules.cardsPerHand {
                return "Five \(name): a flush for everyone"
            }
            return count == PokerRules.cardsPerHand - 1
                ? "Four \(name): any \(name.dropLast()) makes a flush"
                : "Three \(name): flush possible"
        }
        let ranks = Dictionary(grouping: board, by: \.rank).mapValues(\.count)
        if ranks.values.contains(where: { $0 >= PokerRules.pairSize }) {
            return "Paired board: full house possible"
        }
        if straightPossible(board) { return "Straight possible" }
        return nil
    }

    private static func potNote(_ spot: CoachSpot) -> String? {
        let context = spot.context
        let stack = context.seats[context.seat].stack
        if context.board.isEmpty, spot.preflopRaiseCount >= manyRaises {
            return "\(spot.preflopRaiseCount) raises: expect very strong hands"
        }
        guard context.pot >= bigPotBigBlinds * context.bigBlind else { return nil }
        return "\(bigPotPrefix) \(context.pot), you have \(stack) left"
    }

    /// Three distinct board ranks inside one five-rank window, counting the ace as low too.
    private static func straightPossible(_ board: [Card]) -> Bool {
        var ranks = Set(board.map { $0.rank.rawValue })
        if ranks.contains(Rank.ace.rawValue) { ranks.insert(Rank.two.rawValue - 1) }
        let needed = PokerRules.cardsPerHand - PokerRules.holeCards
        return (Rank.two.rawValue - 1...Rank.ten.rawValue).contains { low in
            ranks.filter { (low..<(low + PokerRules.cardsPerHand)).contains($0) }.count >= needed
        }
    }

    private static func suitName(_ suit: Suit) -> String {
        switch suit {
        case .clubs: "clubs"
        case .diamonds: "diamonds"
        case .hearts: "hearts"
        case .spades: "spades"
        }
    }

}
