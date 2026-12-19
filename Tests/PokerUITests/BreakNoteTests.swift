import Foundation
import PokerCore
@testable import PokerUI
import Testing

/// Seeded live play with injected stacks; no direct mutation of session accounting.
enum BreakNoteFixture {
    static let seed: UInt64 = 12
    static let initialButton = 3  // Human acts first before the flop.
    static let decisionLimit = 100
    static let handLimit = 500
    static let initialBuyIns = 3

    @MainActor static func session(buyIn: BuyIn = .standard) throws -> GameSession {
        var settings = TableSettings()
        settings.coach = .off
        settings.timer = .off
        settings.buyIn = buyIn
        let stacks = Array(repeating: settings.startingStack * initialBuyIns, count: TableRules.trainerSeats)
        return try GameSession(
            settings: settings, seed: seed, actionPause: 0, boardPause: 0,
            initialStacks: stacks, initialButton: initialButton)
    }
    @MainActor static func finish(_ session: GameSession, fold: Bool = false) async throws {
        for _ in 0..<decisionLimit {
            if session.isComplete { return }
            try #require(session.errorMessage == nil)
            let legal = try #require(session.humanLegalActions)
            if fold {
                await session.act(.fold)
            } else if let amount = session.wagerRange?.upperBound, let action = session.wagerAction(amount: amount) {
                await session.act(action)
            } else {
                await session.act(legal.canCheck ? .check : .call)
            }
        }
        Issue.record("Seeded hand did not finish")
    }
    @MainActor static func atThree() async throws -> GameSession {
        let session = try session()
        for _ in 0..<handLimit {
            if session.needsTopUp { session.topUp() }
            await session.startHand()
            try await finish(session)
            if session.buyInsDown == GameSession.breakAfterBuyInsDown && session.breakNote != nil
                && !session.winningCards.isEmpty
            {
                return session
            }
        }
        session.stop()
        throw FixtureError.threeNotReached
    }
    enum FixtureError: Error { case threeNotReached }
}

@MainActor @Test func breakNoteShowsThreeClearsOnDealAndShowsFour() async throws {
    let session = try await BreakNoteFixture.atThree()
    defer { session.stop() }
    #expect(session.isComplete && session.buyInsDown == 3)
    #expect(
        session.breakNote
            == "You are down 3 buy-ins at this table. A good moment to take a break: results swing, and tired play costs more."
    )
    let before = session.sessionNetChips
    #expect(session.needsTopUp)
    session.topUp()
    #expect(session.sessionNetChips == before)
    #expect(session.breakNote != nil)
    await session.startHand()
    #expect(session.breakNote == nil)
    try await BreakNoteFixture.finish(session, fold: true)
    #expect(session.buyInsDown == 3 && session.breakNote == nil)
    var sawFour = false
    for _ in 0..<BreakNoteFixture.handLimit where !sawFour {
        if session.needsTopUp { session.topUp() }
        await session.startHand()
        #expect(session.breakNote == nil)
        try await BreakNoteFixture.finish(session)
        if session.buyInsDown == 4 {
            #expect(
                session.breakNote
                    == "You are down 4 buy-ins at this table. A good moment to take a break: results swing, and tired play costs more."
            )
            sawFour = true
        }
    }
    #expect(sawFour)
}

@MainActor @Test(arguments: BuyIn.allCases) func breakNoteNeverRepeatsRecoveredLevelsAndCountsOnlyResults(
    _ buyIn: BuyIn
) async throws {
    let session = try BreakNoteFixture.session(buyIn: buyIn)
    defer { session.stop() }
    var expectedNet = 0
    var highestShown = 0
    var recovered = false
    var recrossed = false
    var previousLevel = 0
    for _ in 0..<BreakNoteFixture.handLimit {
        if session.needsTopUp {
            session.topUp()
            #expect(session.sessionNetChips == expectedNet)
        }
        await session.startHand()
        #expect(session.breakNote == nil)
        try await BreakNoteFixture.finish(session)
        expectedNet += session.handNetResult
        #expect(session.sessionNetChips == expectedNet)
        let level = max(0, -expectedNet / session.settings.startingStack)
        #expect(session.buyInsDown == level)
        if level >= GameSession.breakAfterBuyInsDown && level > highestShown {
            #expect(session.breakNote?.hasPrefix("You are down \(level) buy-ins") == true)
            highestShown = level
        } else {
            #expect(session.breakNote == nil)
            if recovered && level > previousLevel && level >= GameSession.breakAfterBuyInsDown { recrossed = true }
        }
        if highestShown >= GameSession.breakAfterBuyInsDown && level < highestShown { recovered = true }
        previousLevel = level
        await session.continueAfterReview()  // A repeated completion path cannot count twice.
        #expect(session.sessionNetChips == expectedNet)
        if recrossed { break }
    }
    #expect(recovered && recrossed)
}
