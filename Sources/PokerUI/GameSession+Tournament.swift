import Foundation
import PokerCore

/// How a tournament ended for you.
public struct TournamentResult: Equatable, Sendable {
    /// Your finishing place, 1 for the winner.
    public let place: Int
    /// Players who started.
    public let players: Int
    /// Custom split share when players tie on identical starting stacks in the same hand.
    private let customShare: Double?
    /// Your share of the prize, or nil when the place is not paid.
    public var share: Double? { customShare ?? TournamentRules.payout(forPlace: place) }
    public var isPaid: Bool { (share ?? 0) > 0 }

    public init(place: Int, players: Int, share: Double? = nil) {
        self.place = place
        self.players = players
        self.customShare = share
    }

    /// "You won the tournament" or "You finished 3rd of 6".
    public var headline: String {
        place == 1 ? "You won the tournament" : "You finished \(Self.ordinal(place)) of \(players)"
    }
    /// Whether the place was paid, in one sentence.
    public var detail: String {
        let paid = TournamentRules.placesPaid
        if let share {
            return "\(Self.ordinal(place)) place is paid: \(Self.percent(share)) of the prize."
        }
        return "Outside the paid places: the top \(paid) are paid."
    }

    /// 1st, 2nd, 3rd, 4th: places read the way people say them.
    public static func ordinal(_ number: Int) -> String {
        let teens = 11...13
        let lastDigit = number % 10
        let lastTwo = number % 100
        // 11th, 12th and 13th break the 1st, 2nd, 3rd pattern.
        if teens.contains(lastTwo) { return "\(number)th" }
        switch lastDigit {
        case 1: return "\(number)st"
        case 2: return "\(number)nd"
        case 3: return "\(number)rd"
        default: return "\(number)th"
        }
    }
    static func percent(_ share: Double) -> String { "\(Int((share * ChanceWording.percentScale).rounded()))%" }
}

extension GameSession {
    public var isTournament: Bool { settings.game == .tournament }
    /// The blinds of the hand in progress or just played (before the first hand, the first hand's).
    /// The engine changes them only as a hand is dealt (`prepareTournamentHand`), so between hands they
    /// are still the last hand's.
    public var smallBlind: Int { engine.smallBlind }
    public var bigBlind: Int { engine.bigBlind }
    /// The tournament level of the hand in progress or just played, counted from 1.
    public var levelNumber: Int { TournamentRules.levelIndex(forHand: max(1, handNumber)) + 1 }
    public var isTournamentOver: Bool { tournamentResult != nil }
    /// Players still in the tournament: everyone at a cash table.
    public var playersLeft: Int { seats.filter { !$0.isOut }.count }

    /// "Level 3 · up in 4 hands": when the blinds next rise, counting the hand that will use them.
    public var levelLine: String {
        let hand = max(1, handNumber)
        guard let left = TournamentRules.handsUntilNextLevel(afterHand: hand) else {
            return "Level \(levelNumber) · last level"
        }
        // The new blinds start on the hand after the `left` still to play at this level.
        let untilRise = left + 1
        return "Level \(levelNumber) · " + (untilRise == 1 ? "up next hand" : "up in \(untilRise) hands")
    }

    /// Sets the next hand's blinds from the schedule before it is dealt.
    func prepareTournamentHand() throws {
        guard isTournament else { return }
        let next = TournamentRules.level(forHand: engine.handNumber + 1)
        try engine.setBlinds(small: next.small, big: next.big)
        handStartStacks = engine.snapshot(for: TableSettings.humanSeat).seats.map(\.stack)
    }

    /// After a tournament hand: places everyone knocked out, says so in one sentence, and ends the
    /// tournament when you are out or the last player left.
    /// Returns the sentence to add to the hand's result, or nil when nobody went out.
    func recordKnockouts() -> String? {
        guard isTournament, handStartStacks.count == seats.count else { return nil }
        let remaining = seats.filter { $0.stack > 0 }.count
        // Busted this hand: had chips when dealt, none now. The bigger starting stack places higher.
        let busted = seats.indices.filter { handStartStacks[$0] > 0 && seats[$0].stack == 0 }
            .sorted { handStartStacks[$0] == handStartStacks[$1] ? $0 < $1 : handStartStacks[$0] > handStartStacks[$1] }
        for (offset, seat) in busted.enumerated() { places[seat] = remaining + 1 + offset }
        let you = TableSettings.humanSeat
        if let place = places[you] {
            // TDA Rule 19: simultaneous bust-outs with identical starting stacks split combined payouts.
            let tiedSeats = busted.filter { handStartStacks[$0] == handStartStacks[you] }
            let splitShare: Double?
            if tiedSeats.count > 1 {
                let total = tiedSeats.compactMap { places[$0].flatMap(TournamentRules.payout(forPlace:)) }
                    .reduce(0, +)
                splitShare = total > 0 ? total / Double(tiedSeats.count) : nil
            } else {
                splitShare = nil
            }
            tournamentResult = TournamentResult(place: place, players: seats.count, share: splitShare)
        } else if remaining == 1 {
            places[you] = 1
            tournamentResult = TournamentResult(place: 1, players: seats.count)
        }
        guard !busted.isEmpty else { return nil }
        let parts = busted.map { seat in
            seat == you
                ? "You are out in \(TournamentResult.ordinal(places[seat]!)) place"
                : "\(seats[seat].name) is out in \(TournamentResult.ordinal(places[seat]!)) place"
        }
        return parts.joined(separator: "; ") + "."
    }
}
