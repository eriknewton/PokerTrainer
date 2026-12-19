import Foundation
@testable import PokerCore
import Testing

/// A six-seat spot where you (seat 0) sit at `position`; the named opponents are still in the hand.
private func notesSpot(
    position: Position, board: String = "", pot: Int = 20, stack: Int = 200, live: [(Int, String, Position)],
    raises: Int = 0, raiser: Int? = nil
) throws -> CoachSpot {
    let cards = board.split(separator: " ").map { Card(String($0))! }
    let liveSeats = Set(live.map(\.0))
    let others = Position.ordered(count: 6).filter { $0 != position && !live.map(\.2).contains($0) }
    var spare = others.makeIterator()
    let seats = (0..<6).map { seat in
        let livePosition = live.first { $0.0 == seat }?.2
        return SeatSnapshot(
            playerID: "\(seat)", displayName: seat == 0 ? "You" : "P\(seat)", stack: stack,
            position: seat == 0 ? position : livePosition ?? spare.next()!,
            folded: seat != 0 && !liveSeats.contains(seat), isAllIn: false, streetBet: 0, totalContribution: 0,
            holeCards: seat == 0 ? [Card("As")!, Card("Kd")!] : [])
    }
    let legal = LegalActions(canFold: true, canCheck: true, callAmount: nil, betRange: 2...stack, raiseRange: nil)
    let context = try PolicyContext(
        snapshot: .init(
            state: cards.isEmpty ? .preflop : .flop, seats: seats, button: 0, board: cards, potTotal: pot,
            actingSeat: 0), legalActions: legal, bigBlind: 2)
    return CoachSpot(
        context: context, chanceToWin: 0.5, estimatedOpponentCount: live.count, assumption: "",
        opponents: live.map { .init(seat: $0.0, name: $0.1, personality: .solid, position: $0.2) },
        firstPreflopRaiser: raiser, preflopRaiseCount: raises)
}

@Test func notesNameWhoActsAfterYouAfterTheFlop() throws {
    let spot = try notesSpot(
        position: .bigBlind, board: "2c 7d Ks", live: [(2, "Ines", .button), (3, "Bram", .smallBlind)])
    #expect(CoachNotes.make(spot: spot).first == "Ines acts after you")
    let last = try notesSpot(position: .button, board: "2c 7d Ks", live: [(2, "Ines", .cutoff)])
    #expect(CoachNotes.make(spot: last).first == "You act last")
}

@Test func notesBeforeTheFlopCountPlayersStillToActOrNameTheRaiser() throws {
    let open = try notesSpot(
        position: .cutoff,
        live: [(1, "Otis", .button), (2, "Ines", .smallBlind), (3, "Bram", .bigBlind), (4, "Suki", .underTheGun)])
    #expect(CoachNotes.make(spot: open) == ["3 players act after you"])
    // After the flop the big blind acts before the cutoff; the button acts after the cutoff.
    let raised = try notesSpot(position: .bigBlind, live: [(2, "Ines", .cutoff)], raises: 1, raiser: 2)
    #expect(CoachNotes.make(spot: raised).first == "Ines raised and will act after you")
    let behind = try notesSpot(position: .button, live: [(2, "Ines", .cutoff)], raises: 1, raiser: 2)
    #expect(CoachNotes.make(spot: behind).first == "Ines raised; you will act after Ines")
    let reraised = try notesSpot(position: .smallBlind, live: [(2, "Ines", .button)], raises: 2, raiser: 2)
    #expect(CoachNotes.make(spot: reraised).first == "Ines raised and will act after you")
    #expect(CoachNotes.make(spot: reraised).last?.hasPrefix("2 raises") == true)
}

@Test func notesSayWhatTheBoardAllowsAndFlagABigPot() throws {
    #expect(CoachNotes.boardNote(boardCards("2h 7h Kh")) == "Three hearts: flush possible")
    #expect(CoachNotes.boardNote(boardCards("2h 7h Kh 9h")) == "Four hearts: any heart makes a flush")
    #expect(CoachNotes.boardNote(boardCards("7c 7d Ks")) == "Paired board: full house possible")
    #expect(CoachNotes.boardNote(boardCards("5c 7d 8s")) == "Straight possible")
    #expect(CoachNotes.boardNote(boardCards("Ac 2d 4s")) == "Straight possible")
    #expect(CoachNotes.boardNote(boardCards("2c 7d Ks")) == nil)
    let big = try notesSpot(position: .button, board: "2c 7d Ks", pot: 140, stack: 180, live: [(2, "Ines", .cutoff)])
    #expect(CoachNotes.make(spot: big).last == "Big pot: 140, you have 180 left")
}

@Test func notesNeverUseJargonOrSayWhatToDo() throws {
    let spots = [
        try notesSpot(position: .bigBlind, board: "2h 7h Kh 9h", pot: 300, live: [(2, "Ines", .button)]),
        try notesSpot(position: .underTheGun, live: [(1, "Otis", .button), (2, "Ines", .cutoff)]),
    ]
    for spot in spots {
        for note in CoachNotes.make(spot: spot) {
            for banned in ["equity", "pot odds", "outs", "range", "solver", "you should", "fold", "call", "raise "] {
                #expect(!note.lowercased().contains(banned), "\(note)")
            }
        }
    }
}

@Test func previewMatchesTheGradeAndWaitsForAChance() throws {
    var spot = try notesSpot(position: .button, board: "2c 7d Ks", pot: 30, live: [(2, "Ines", .bigBlind)])
    spot.chanceToWin = nil
    #expect(CoachGrader.preview(spot: spot, played: .bet(10)) == nil)
    spot.chanceToWin = 0.3
    for action in [PlayerAction.check, .bet(10), .bet(30), .bet(200)] {
        let preview = try #require(CoachGrader.preview(spot: spot, played: action))
        let grade = CoachGrader.grade(spot: spot, played: action)
        #expect(preview.verdict == grade.verdict)
        #expect(preview.rule == grade.rule)
        #expect(preview.headline.hasPrefix("If you "))
    }
    #expect(CoachGrader.preview(spot: spot, played: .call) == nil)
}

private func boardCards(_ text: String) -> [Card] { text.split(separator: " ").map { Card(String($0))! } }
