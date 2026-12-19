/// Public seat information available to a policy. This type has no hole-card field.
public struct PolicySeat: Equatable, Sendable {
    /// Uncommitted chips.
    public let stack: Int
    /// Position relative to the button.
    public let position: Position
    /// Whether this seat has folded.
    public let folded: Bool
    /// Whether this seat is all in.
    public let isAllIn: Bool
    /// Chips committed this street.
    public let streetBet: Int
    /// Public total committed this hand, used to cap pots a short stack can win.
    public let totalContribution: Int
    /// Out of a tournament (also folded); its position is a placeholder.
    public var isOut = false
}

/// Failure to create a decision context outside a live actor's turn.
public enum PolicyError: Error, Equatable, Sendable { case noDecision, invalidContext }

/// A policy's complete view: its own cards, public information, and legal actions only.
/// No engine, deck seed, privileged history, or opponents' cards can be accessed through it.
public struct PolicyContext: Equatable, Sendable {
    /// The acting seat's index.
    public let seat: Int
    /// Only this seat's two private cards.
    public let holeCards: [Card]
    /// Public information for every seat, in clockwise order.
    public let seats: [PolicySeat]
    /// The current betting street.
    public let state: HandState
    /// Public community cards.
    public let board: [Card]
    /// Current pot, including bets already paid.
    public let pot: Int
    /// Big blind used to express opening sizes.
    public let bigBlind: Int
    /// Dealer seat index.
    public let button: Int
    /// Exactly the decisions the engine allows now.
    public let legalActions: LegalActions
    /// Every betting action so far this hand, in order. Public: every player at the table saw them.
    public let line: [LineAction]
    /// A tournament hand: chips cannot be bought back, so short stacks go all in or fold
    /// (`ShortStackChart`). False at a cash table, whose play this flag never changes.
    public let tournament: Bool
    /// Players still in the tournament (dealt into this hand); the whole table at a cash game.
    public var playersLeft: Int { seats.filter { !$0.isOut }.count }
    /// This seat's chips before the hand, in big blinds: what it can still put in plus what it has.
    public var stackInBigBlinds: Double {
        Double(seats[seat].stack + seats[seat].totalContribution) / Double(bigBlind)
    }
    /// Chips already in the pot that this seat could win by calling, excluding excess side pots.
    /// Add callAmount to this quantity when computing the price of a call.
    public var potAvailableToCall: Int {
        let maximumContribution = seats[seat].totalContribution + (legalActions.callAmount ?? 0)
        return seats.reduce(0) { $0 + min($1.totalContribution, maximumContribution) }
    }

    /// Substitutes a hypothetical holding without changing any public decision information.
    public func holding(_ cards: [Card]) throws -> PolicyContext {
        guard cards.count == PokerRules.holeCards, Set(cards + board).count == cards.count + board.count else {
            throw PolicyError.invalidContext
        }
        return PolicyContext(
            seat: seat, holeCards: cards, seats: seats, state: state, board: board,
            pot: pot, bigBlind: bigBlind, button: button, legalActions: legalActions, line: line,
            tournament: tournament)
    }

    private init(
        seat: Int, holeCards: [Card], seats: [PolicySeat], state: HandState, board: [Card],
        pot: Int, bigBlind: Int, button: Int, legalActions: LegalActions, line: [LineAction], tournament: Bool
    ) {
        self.seat = seat
        self.holeCards = holeCards
        self.seats = seats
        self.state = state
        self.board = board
        self.pot = pot
        self.bigBlind = bigBlind
        self.button = button
        self.legalActions = legalActions
        self.line = line
        self.tournament = tournament
    }

    /// Builds from an actor-filtered snapshot and its matching engine legal actions.
    /// Other seats' card fields are discarded even if a caller supplied exposed cards.
    public init(
        snapshot: TableSnapshot, legalActions: LegalActions, bigBlind: Int, line: [LineAction] = [],
        tournament: Bool = false
    ) throws {
        guard let actor = snapshot.actingSeat, snapshot.seats.indices.contains(actor) else {
            throw PolicyError.noDecision
        }
        guard bigBlind > 0, snapshot.potTotal >= 0,
            [.preflop, .flop, .turn, .river].contains(snapshot.state),
            snapshot.seats[actor].holeCards.count == PokerRules.holeCards,
            legalActions.canFold || legalActions.canCheck || legalActions.callAmount != nil
                || legalActions.betRange != nil || legalActions.raiseRange != nil
        else { throw PolicyError.invalidContext }
        seat = actor
        holeCards = snapshot.seats[actor].holeCards
        seats = snapshot.seats.map {
            PolicySeat(
                stack: $0.stack, position: $0.position, folded: $0.folded,
                isAllIn: $0.isAllIn, streetBet: $0.streetBet,
                totalContribution: $0.totalContribution, isOut: $0.isOut)
        }
        state = snapshot.state
        board = snapshot.board
        pot = snapshot.potTotal
        self.bigBlind = bigBlind
        button = snapshot.button
        self.legalActions = legalActions
        self.line = line
        self.tournament = tournament
    }
}

extension TableEngine {
    /// Returns the current actor's privacy-safe policy input, or throws between decisions.
    public func policyContext() throws -> PolicyContext {
        guard let actor = actingSeat, let legal = legalActions else { throw PolicyError.noDecision }
        return try PolicyContext(
            snapshot: snapshot(for: actor), legalActions: legal, bigBlind: bigBlind,
            line: LineAction.line(from: events), tournament: bustedSeats == .out)
    }
}
