import Foundation
@testable import PokerCore
import Testing

/// You (seat 0, big blind) check the river and Otis (seat 2, on the button) bets into you.
private func riverBetSpot(bettor: PlayerPersonality = .bully, read: PlayerRead?) throws -> CoachSpot {
    let board = "2c 7d Ks 9h 4s".split(separator: " ").map { Card(String($0))! }
    let positions: [Position] = [.bigBlind, .underTheGun, .button, .hijack, .cutoff, .smallBlind]
    let seats = (0..<6).map { seat in
        SeatSnapshot(
            playerID: "\(seat)", displayName: seat == 0 ? "You" : "P\(seat)", stack: 180,
            position: positions[seat], folded: seat != 0 && seat != 2, isAllIn: false,
            streetBet: seat == 2 ? 20 : 0, totalContribution: 20,
            holeCards: seat == 0 ? [Card("Kc")!, Card("8c")!] : [])
    }
    let legal = LegalActions(canFold: true, canCheck: false, callAmount: 20, betRange: nil, raiseRange: 40...180)
    let line = [
        LineAction(seat: 0, street: .river, action: .check, paid: 0),
        LineAction(seat: 2, street: .river, action: .bet(20), paid: 20),
    ]
    let context = try PolicyContext(
        snapshot: .init(state: .river, seats: seats, button: 2, board: board, potTotal: 60, actingSeat: 0),
        legalActions: legal, bigBlind: 2, line: line)
    var spot = CoachSpot(
        context: context, chanceToWin: 0.4, estimatedOpponentCount: 1, assumption: "",
        opponents: [.init(seat: 2, name: "Otis", personality: bettor, position: .button)], bettorSeat: 2,
        lastAggressorSeat: 2)
    spot.read = read
    return spot
}

private func read(riverFolds hits: Int, of chances: Int) -> PlayerRead {
    var read = PlayerRead()
    read.foldsToRiverBet = .init(chances: chances, hits: hits)
    return read
}

@Test func theCoachNamesTheHabitAProIsPressing() throws {
    let spot = try riverBetSpot(read: read(riverFolds: 15, of: 20))
    #expect(CoachNotes.make(spot: spot).first == "They know you fold to 15 of 20 river bets")
    let options = CoachGrader.options(for: spot)
    let plan = CoachGrader.adjustment(spot, CoachGrader.baseline(spot, options, openingRange: nil), options)
    #expect(plan.reason.contains("folded to 15 of 20 bets on the river"))
    #expect(plan.reason.contains("bet here with many hands that would otherwise give up"))
    #expect(plan.reason.contains("Your chance to win already counts that"))
}

@Test func theCoachNamesCallingTooMuchToo() throws {
    let spot = try riverBetSpot(read: read(riverFolds: 3, of: 20))
    #expect(CoachNotes.make(spot: spot).first == "They know you fold to only 3 of 20 river bets")
    let options = CoachGrader.options(for: spot)
    let plan = CoachGrader.adjustment(spot, CoachGrader.baseline(spot, options, openingRange: nil), options)
    #expect(plan.reason.contains("bet more medium hands they expect you to pay"))
}

@Test func noHabitNoteWithoutAProAClearLeanOrEnoughHands() throws {
    // Typical rate, too few chances, or a non-pro bettor: nothing to name.
    let typical = try riverBetSpot(read: read(riverFolds: 10, of: 20))
    #expect(typical.read?.pressedHabit(in: typical) == nil)
    let early = try riverBetSpot(read: read(riverFolds: 9, of: 10))
    #expect(early.read?.pressedHabit(in: early) == nil)
    let notPro = try riverBetSpot(bettor: .aggressive, read: read(riverFolds: 15, of: 20))
    #expect(notPro.read?.pressedHabit(in: notPro) == nil)
    #expect(CoachNotes.make(spot: notPro).allSatisfy { !$0.hasPrefix("They know") })
}
