import Foundation
import PokerCore

/// Injectable monotonic time and suspension, shared by action pacing and decision deadlines.
public struct SessionClock: Sendable {
    public var now: @Sendable () -> TimeInterval
    public var sleep: @Sendable (TimeInterval) async throws -> Void
    public init(
        now: @escaping @Sendable () -> TimeInterval, sleep: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        self.now = now
        self.sleep = sleep
    }
    public static let continuous = Self(
        now: { ProcessInfo.processInfo.systemUptime },
        sleep: { seconds in
            try await Task.sleep(for: .seconds(seconds))
        })
}

/// An exact legal wager and its plain-English sizing label.
public struct BetChoice: Identifiable, Equatable, Sendable {
    public var id: String { label }
    public let label: String
    public let amount: Int
}

/// Public seat information plus presentation labels, never unrevealed opponent cards.
public struct SessionSeat: Identifiable, Sendable {
    public let id: Int
    public var name: String
    public var stack: Int
    public var position: Position
    public var personalityLabel: String
    public var folded: Bool
    public var isAllIn: Bool
    public var currentBet: Int
    public var lastAction: String
    public var cards: [Card]
    /// Out of a tournament: shown dimmed as "Out", dealt no cards, skipped by the order of play.
    public var isOut = false
    public var positionName: String { position.rawValue }
}

/// Bounded sampled equity and the immediate call price under explicit range assumptions.
public struct CallAdvice: Sendable {
    public let equity: Double
    public var opponentCount: Int = 1
    public let price: Double
    public let assumption: String
    public var verdict: String
    public var opponentHands: EquityOpponent? = nil
    /// Your outs after the flop or the turn; nil before the flop and on the river.
    public var outs: HandOuts? = nil
}

/// One immutable decision and its public context, retained only for the current hand.
public struct DecisionReview: Identifiable, Sendable {
    public let id: Int
    public let spot: CoachSpot
    public let grade: CoachGrade
    public let context: String
    public var cards: [Card] { spot.context.holeCards }
    public var board: [Card] { spot.context.board }
    public var action: String { grade.headline }
    public var street: String {
        spot.context.state == .preflop ? "Before the flop" : spot.context.state.rawValue.capitalized
    }
    public var pot: Int { spot.context.pot }
    public var position: Position { spot.context.seats[spot.context.seat].position }
}
