/// One public betting action this hand, as every player at the table saw it.
public struct LineAction: Equatable, Sendable {
    public let seat: Int
    public let street: HandState
    public let action: PlayerAction
    /// Chips this action put in.
    public let paid: Int
    public init(seat: Int, street: HandState, action: PlayerAction, paid: Int) {
        self.seat = seat
        self.street = street
        self.action = action
        self.paid = paid
    }

    /// The betting actions of the current hand; blinds, deals and awards are left out.
    public static func line(from events: [HandEvent]) -> [LineAction] {
        events.compactMap { event in
            guard case .action(let seat, let street, let action, let paid, _) = event else { return nil }
            return LineAction(seat: seat, street: street, action: action, paid: paid)
        }
    }

    public var isAggressive: Bool {
        switch action {
        case .bet, .raise: true
        default: false
        }
    }
}

/// Questions about the hand so far that a thinking player asks before acting. Public information only.
extension PolicyContext {
    public func actions(on street: HandState) -> [LineAction] { line.filter { $0.street == street } }

    /// Raises before the flop, in order (the first is the opening raise).
    public var preflopRaisers: [Int] { actions(on: .preflop).filter(\.isAggressive).map(\.seat) }

    /// The player who made the last raise before the flop, if anyone raised.
    public var preflopAggressor: Int? { preflopRaisers.last }

    /// The player who bet or raised last on a street.
    public func aggressor(on street: HandState) -> Int? { actions(on: street).last(where: \.isAggressive)?.seat }

    /// The street before the current one, or nil before the flop.
    public var previousStreet: HandState? {
        switch state {
        case .flop: .preflop
        case .turn: .flop
        case .river: .turn
        default: nil
        }
    }

    /// Whether `seat` has checked on the current street.
    public func checked(_ seat: Int, on street: HandState) -> Bool {
        actions(on: street).contains { $0.seat == seat && $0.action == .check }
    }

    /// Players still in the hand other than the acting seat.
    public var liveOpponents: [Int] {
        seats.indices.filter { $0 != seat && !seats[$0].folded }
    }

    /// Whether every live opponent acts before this seat after the flop (this seat has position).
    public var actsLast: Bool {
        liveOpponents.allSatisfy { distanceFromButton($0) < distanceFromButton(seat) }
    }

    /// Seats counted clockwise from the small blind: the button is acting last after the flop.
    public func distanceFromButton(_ index: Int) -> Int {
        (index - button - 1 + seats.count) % seats.count
    }

    /// Chips behind compared with the pot: under about 1 the next bet commits everything.
    public var stackToPot: Double {
        let behind = liveOpponents.map { seats[$0].stack }.max().map { min($0, seats[seat].stack) } ?? 0
        return Double(behind) / Double(max(1, pot))
    }
}
