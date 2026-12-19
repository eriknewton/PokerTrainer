// Named seat counts keep position layouts readable without numeric poker cases.
private enum TableSize: Int {
    case headsUp = 2
    case threeHanded, fourHanded, fiveHanded, sixHanded, sevenHanded, eightHanded, nineHanded
}

/// Named table limits and dealing rules for no-limit Texas hold 'em.
public enum TableRules {
    /// Fewest players in a hand.
    public static let minimumSeats = TableSize.headsUp.rawValue
    /// Most players supported at a table.
    public static let maximumSeats = TableSize.nineHanded.rawValue
    /// Table size used by the trainer.
    public static let trainerSeats = TableSize.sixHanded.rawValue
    /// Cards burned before each community-card street.
    public static let burnCards = 1
}

/// A seat's role relative to the dealer; offsets increase clockwise.
public enum Position: String, Codable, Sendable, CaseIterable {
    case button = "Button"
    case smallBlind = "Small blind"
    case bigBlind = "Big blind"
    case underTheGun = "Under the gun"
    case underTheGunPlusOne = "Under the gun plus one"
    case underTheGunPlusTwo = "Under the gun plus two"
    case middle = "Middle position"
    case hijack = "Hijack"
    case cutoff = "Cutoff"

    public static func ordered(count: Int) -> [Position] {
        guard count > 0 else { return [] }
        if count == 1 { return [.button] }
        return switch TableSize(rawValue: count) {
        case .headsUp: [.button, .bigBlind]
        case .threeHanded: [.button, .smallBlind, .bigBlind]
        case .fourHanded: [.button, .smallBlind, .bigBlind, .cutoff]
        case .fiveHanded: [.button, .smallBlind, .bigBlind, .hijack, .cutoff]
        case .sixHanded: [.button, .smallBlind, .bigBlind, .underTheGun, .hijack, .cutoff]
        case .sevenHanded: [.button, .smallBlind, .bigBlind, .underTheGun, .middle, .hijack, .cutoff]
        case .eightHanded:
            [.button, .smallBlind, .bigBlind, .underTheGun, .underTheGunPlusOne, .middle, .hijack, .cutoff]
        default:
            [
                .button, .smallBlind, .bigBlind, .underTheGun, .underTheGunPlusOne,
                .underTheGunPlusTwo, .middle, .hijack, .cutoff,
            ]
        }
    }
}

/// The explicit phases of a hand. A newly created table is complete, ready to deal.
public enum HandState: String, Codable, Sendable {
    case preflop, flop, turn, river, showdown, complete
}

/// Immutable player identity and initial chip balance. Seat indices are clockwise.
public struct TablePlayer: Equatable, Sendable, Codable {
    /// Stable caller-supplied identity.
    public let id: String
    /// Name displayed at the table.
    public let displayName: String
    /// Chips supplied when constructing the table.
    public let stack: Int
    /// Creates a player; table initialization validates the balance and identity.
    public init(id: String, displayName: String, stack: Int) {
        self.id = id
        self.displayName = displayName
        self.stack = stack
    }
}

/// Blind sizes and the balance restored by a top-up.
public struct TableConfiguration: Equatable, Sendable, Codable {
    /// Required small blind.
    public let smallBlind: Int
    /// Required big blind and minimum opening bet.
    public let bigBlind: Int
    /// Target balance for a player receiving a top-up.
    public let startingStack: Int
    /// Creates settings; table initialization validates positive, ordered amounts.
    public init(smallBlind: Int, bigBlind: Int, startingStack: Int) {
        self.smallBlind = smallBlind
        self.bigBlind = bigBlind
        self.startingStack = startingStack
    }
}

/// What happens to a seat that runs out of chips.
public enum BustedSeatRule: String, Sendable, Codable {
    /// Cash game: an opponent refills automatically; the human tops up on request.
    case refill
    /// Tournament: the seat is out for good. It gets no cards, posts no blinds, and the button and
    /// positions skip it.
    case out
}

/// A decision. Bet and raise amounts are total chips committed on this street, not increments.
public enum PlayerAction: Equatable, Sendable, Codable {
    case fold, check, call
    case bet(Int)
    case raise(to: Int)
}

/// Exactly the available choices; nil amounts/ranges mean that action is unavailable.
/// A range below the normal minimum contains only the player's all-in amount.
public struct LegalActions: Equatable, Sendable {
    /// Whether folding is available (including when checking is possible).
    public let canFold: Bool
    /// Whether checking is available.
    public let canCheck: Bool
    /// Chips actually paid by a call, capped by the player's stack.
    public let callAmount: Int?
    /// Inclusive legal opening-bet totals, or a singleton short all-in.
    public let betRange: ClosedRange<Int>?
    /// Inclusive legal raise-to totals, or a singleton short all-in.
    public let raiseRange: ClosedRange<Int>?

    /// Constructs a legal-action value for a captured decision or an authored teaching example.
    public init(
        canFold: Bool, canCheck: Bool, callAmount: Int?, betRange: ClosedRange<Int>?, raiseRange: ClosedRange<Int>?
    ) {
        self.canFold = canFold
        self.canCheck = canCheck
        self.callAmount = callAmount
        self.betRange = betRange
        self.raiseRange = raiseRange
    }

    /// Tests whether this exact decision is legal without modifying anything.
    public func contains(_ action: PlayerAction) -> Bool {
        switch action {
        case .fold: canFold
        case .check: canCheck
        case .call: callAmount != nil
        case .bet(let amount): betRange?.contains(amount) == true
        case .raise(let amount): raiseRange?.contains(amount) == true
        }
    }
}

/// A contribution layer: index zero is the main pot; later layers are side pots.
public struct Pot: Equatable, Sendable, Codable {
    /// Chips in this layer.
    public let amount: Int
    /// Clockwise seat indices still entitled to win it.
    public let eligibleSeats: [Int]
}

/// An ordered, privileged hand-history record. Hole-card events contain private information;
/// give player-facing consumers snapshots rather than this audit log.
public enum HandEvent: Equatable, Sendable, Codable {
    case topUp(seat: Int, amount: Int)
    case handStarted(number: Int, button: Int, deckSeed: UInt64)
    case blindPosted(seat: Int, position: Position, amount: Int)
    case holeCardsDealt(seat: Int, cards: [Card])
    case action(seat: Int, street: HandState, action: PlayerAction, paid: Int, streetTotal: Int)
    case streetDealt(street: HandState, cards: [Card])
    case uncalledBetReturned(seat: Int, amount: Int)
    case showdownHand(seat: Int, cards: [Card], bestFive: [Card])
    case potAwarded(pot: Pot, seat: Int, amount: Int)
    case handCompleted
}

/// Validation failures never modify the table.
public enum TableError: Error, Equatable, Sendable {
    case invalidConfiguration, invalidPlayers, invalidSeat
    case handInProgress, handNotStarted, humanNeedsTopUp
    case notPlayersTurn, illegalAction, actionRequired, cannotAdvance
    case chipOverflow
    /// Tournament only: one player is left, or chips cannot be added.
    case notEnoughPlayers, noTopUps
}

/// Read-only information about one seat, filtered for the snapshot viewer.
public struct SeatSnapshot: Equatable, Sendable {
    /// Stable player identity.
    public let playerID: String
    /// Human-readable player name.
    public let displayName: String
    /// Current uncommitted chips.
    public let stack: Int
    /// Current position; the heads-up button also posts the small blind.
    public let position: Position
    /// Whether this player has folded.
    public let folded: Bool
    /// Whether this player has committed their entire stack and remains in the hand.
    public let isAllIn: Bool
    /// Contribution on the current betting street.
    public let streetBet: Int
    /// Total chips committed this hand, including earlier streets; zero after pots are awarded.
    public let totalContribution: Int
    /// Private cards for the viewer, or exposed showdown cards; otherwise empty.
    public let holeCards: [Card]
    /// Out of a tournament: not dealt in, or lost its last chip in the hand just finished. A seat not
    /// dealt in is also folded, and its position is a placeholder that may repeat a live seat's.
    public let isOut: Bool

    /// Creates a public seat snapshot; callers must redact other players' private cards.
    public init(
        playerID: String, displayName: String, stack: Int, position: Position, folded: Bool,
        isAllIn: Bool, streetBet: Int, totalContribution: Int, holeCards: [Card], isOut: Bool = false
    ) {
        self.playerID = playerID
        self.displayName = displayName
        self.stack = stack
        self.position = position
        self.folded = folded
        self.isAllIn = isAllIn
        self.streetBet = streetBet
        self.totalContribution = totalContribution
        self.holeCards = holeCards
        self.isOut = isOut
    }
}

/// A value snapshot suitable for UI or opponent decisions, with private cards redacted.
public struct TableSnapshot: Equatable, Sendable {
    /// Current named phase.
    public let state: HandState
    /// Seats in clockwise order.
    public let seats: [SeatSnapshot]
    /// Dealer's seat index.
    public let button: Int
    /// Public community cards.
    public let board: [Card]
    /// All committed, not yet awarded chips (including bets on this street).
    public let potTotal: Int
    /// Player who must act, or nil when advance() is needed or the hand is complete.
    public let actingSeat: Int?

    /// Creates a captured public table state, also useful for deterministic teaching examples.
    public init(state: HandState, seats: [SeatSnapshot], button: Int, board: [Card], potTotal: Int, actingSeat: Int?) {
        self.state = state
        self.seats = seats
        self.button = button
        self.board = board
        self.potTotal = potTotal
        self.actingSeat = actingSeat
    }
}
