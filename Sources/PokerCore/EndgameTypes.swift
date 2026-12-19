import Foundation

/// Synchronous native boundary. Implementations must be safe to call from a detached task.
public protocol EndgameEngine: Sendable {
    func query(_ request: String) throws -> String
    func cancel()
}

extension EndgameEngine {
    public func cancel() {}
}

/// One protocol choice; wager amounts are the actor's total chips on this street.
public enum EndgameAction: Sendable, Equatable {
    case fold, check, call
    case bet(Int)
    case raise(to: Int)
    case allIn(to: Int)

    public var token: String {
        switch self {
        case .fold: "f"
        case .check: "x"
        case .call: "c"
        case .bet(let number): "b\(number)"
        case .raise(let number): "r\(number)"
        case .allIn(let number): "a\(number)"
        }
    }

    public init(token: String) throws {
        switch token {
        case "f": self = .fold
        case "x": self = .check
        case "c": self = .call
        default:
            let digits = token.dropFirst()
            guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                let number = Int(digits), number > 0
            else { throw EndgameError.invalidAction(token) }
            switch token.first {
            case "b": self = .bet(number)
            case "r": self = .raise(to: number)
            case "a": self = .allIn(to: number)
            default: throw EndgameError.invalidAction(token)
            }
        }
    }
}

/// Public-information starting holdings and the actions already taken on one street.
public struct EndgameSpot: Sendable, Equatable {
    public var board: [Card]
    public var pot: Int
    public var stack: Int
    public var first: [WeightedCombination]
    public var second: [WeightedCombination]
    public var line: [EndgameAction]

    public init(
        board: [Card], pot: Int, stack: Int, first: [WeightedCombination],
        second: [WeightedCombination], line: [EndgameAction] = []
    ) {
        self.board = board
        self.pot = pot
        self.stack = stack
        self.first = first
        self.second = second
        self.line = line
    }
}

/// Editable phone budgets and tree sizes, pending measurements of the native implementation.
public struct EndgameTuning: Sendable, Equatable {
    /// One medium turn bet keeps the larger turn tree bounded.
    public static let turnBet = "66%"
    /// One conventional raise multiple bounds turn branching.
    public static let turnRaise = "3x"
    /// Three river sizes allow small value bets, ordinary bets, and large bets.
    public static let riverBet = "33%,75%,150%"
    /// One conventional raise multiple bounds river branching.
    public static let riverRaise = "3x"
    /// Stop once the remaining gap is half a percent of the starting pot.
    public static let target = 0.5
    /// Hard round budget bounds work even when the target cannot be reached.
    public static let iterations = 300
    /// The extra card to come needs a larger time budget.
    public static let turnSeconds = 4.0
    /// The smaller river tree gets a shorter time budget.
    public static let riverSeconds = 2.0
    public var seconds: Double
    public var turnBet: String = Self.turnBet
    public var turnRaise: String = Self.turnRaise
    public var turnDonk: String? = nil
    public var riverBet: String = Self.riverBet
    public var riverRaise: String = Self.riverRaise
    public init(street: HandState) { seconds = street == .turn ? Self.turnSeconds : Self.riverSeconds }
    /// Explicit override also reproduces the shared fixture's historical four-second budget.
    public init(seconds: Double) { self.seconds = seconds }
}

/// Typed invalid-text and unusable-answer failures, consumed by the ordinary-policy fallback.
public enum EndgameError: Error, Sendable, Equatable {
    case missingKey(String)
    case invalidValue(String)
    case invalidAction(String)
    case invalidHand(String)
    case engine(String)
    case unusableAnswer
}

/// Position in the two-player postflop action order.
public enum EndgameActor: String, Sendable, Equatable { case first, second }
/// Whether this point needs a decision, another community card, or settlement.
public enum EndgameNode: String, Sendable, Equatable { case decision, chance, terminal }
/// Successful answers only; error responses throw EndgameError.engine instead.
public enum EndgameStatus: String, Sendable, Equatable { case ok }
/// Probabilities (and optional per-action EVs in chips) for one concrete holding, in the answer's action order.
public struct EndgameStrategy: Sendable, Equatable {
    public let cards: [Card]
    public let probabilities: [Double]
    public let expectedValues: [Double]?
    public init(cards: [Card], probabilities: [Double], expectedValues: [Double]? = nil) {
        self.cards = cards
        self.probabilities = probabilities
        self.expectedValues = expectedValues
    }
}
/// Parsed point in the native calculation, including public action-conditioned holdings.
public struct EndgameAnswer: Sendable, Equatable {
    public let status: EndgameStatus
    public let node: EndgameNode
    public let actor: EndgameActor?
    public let actions: [EndgameAction]
    public let first: [WeightedCombination]
    public let second: [WeightedCombination]
    public let strategy: [EndgameStrategy]
    public let seconds: Double
    public let rounds: Int
    public let gap: Double
    public let memory: Double
    public let solved: Bool
}
