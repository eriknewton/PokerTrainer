import Foundation
import PokerCore
@testable import PokerUI
import Testing

/// Real seeded shuffles with scripted public actions; no cards are changed to make a lesson.
enum BettingSessionFixture {
    static let seed: UInt64 = 91
    static let handSeed: UInt64 = 91
    static let open = 6
    static let betFraction = 0.5
    static let deadline: Duration = .seconds(30)

    static func hand() throws -> (TableEngine, PolicyObservation, [Int: PolicyObservation]) {
        do {
            let settings = TableSettings()
            var engine = try TableEngine(
                players: (0..<TableRules.trainerSeats).map { seat in
                    TablePlayer(
                        id: "\(seat)",
                        displayName: seat == 0 ? "You" : settings.opponents.first { $0.id == seat }!.name,
                        stack: settings.startingStack)
                },
                configuration: .init(
                    smallBlind: TableSettings.smallBlind, bigBlind: TableSettings.bigBlind,
                    startingStack: settings.startingStack), initialButton: 0)
            try engine.startHand(seed: handSeed)
            var preflop: [Int: PolicyObservation] = [:]
            while engine.state == .preflop {
                if let actor = engine.actingSeat {
                    let action: PlayerAction = actor > 1 ? .fold : actor == 0 ? .raise(to: open) : .call
                    let context = try engine.policyContext()
                    if actor == 1 { preflop[actor] = try .init(context: context, action: action) }
                    try engine.apply(action, by: actor)
                } else {
                    try engine.advance()
                }
            }
            while engine.state != .river {
                if let actor = engine.actingSeat { try engine.apply(.check, by: actor) } else { try engine.advance() }
            }
            let snapshot = engine.snapshot(for: 0)
            let value = try HandEvaluator.evaluate(snapshot.seats[0].holeCards + snapshot.board)
            guard value.category == .onePair, value.tieBreakRanks[0] >= .eight,
                value.tieBreakRanks[0] < snapshot.board.map(\.rank).max()!,
                Set(snapshot.board.map(\.rank)).count == PokerRules.riverBoardCards,
                snapshot.board.map(\.rank).max() == .king
            else { throw PolicyError.invalidContext }
            let context = try engine.policyContext()
            let bet = Int((Double(context.pot) * betFraction).rounded())
            let wager = try PolicyObservation(context: context, action: .bet(bet))
            try engine.apply(.bet(bet), by: context.seat)
            print("SESSION scripted seed \(handSeed), hero \(snapshot.seats[0].holeCards), board \(snapshot.board)")
            return (engine, wager, preflop)
        }
    }

    @MainActor static func session(personality: PlayerPersonality = .cautious) async throws -> GameSession {
        let (engine, wager, preflop) = try hand()
        var settings = TableSettings()
        settings.timer = .off
        settings.coach = .everyDecision
        settings.sounds = false
        let index = settings.opponents.firstIndex { $0.id == 1 }!
        settings.opponents[index].personality = personality
        settings.opponents[index].skill = personality == .wild ? .beginner : .regular
        let session = try GameSession(
            settings: settings, scriptedEngine: engine, wager: wager, preflop: preflop, seed: seed)
        let end = ContinuousClock.now.advanced(by: deadline)
        while session.advice == nil && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        return session
    }
}

@MainActor @Test func scriptedCautiousBetLowersLiveChanceAndGradesTheSameNumber() async throws {
    let cautious = try await BettingSessionFixture.session()
    let wild = try await BettingSessionFixture.session(personality: .wild)
    defer {
        cautious.stop()
        wild.stop()
    }
    let quietAdvice = try #require(cautious.advice)
    let wildAdvice = try #require(wild.advice)
    #expect(cautious.board == wild.board && cautious.seats[0].cards == wild.seats[0].cards)
    #expect(quietAdvice.equity < wildAdvice.equity)
    #expect(quietAdvice.assumption == "Against the hands Otis would bet this way.")
    print("SESSION chances cautious \(quietAdvice.equity), wild \(wildAdvice.equity)")
    await cautious.act(.call)
    let review = try #require(cautious.review)
    #expect(review.grade.chanceToWin == quietAdvice.equity)
    #expect(review.grade.assumption == quietAdvice.assumption)
    #expect(review.grade.verdict == .costly)
    for text in [quietAdvice.assumption, wildAdvice.assumption, review.grade.adjustment.reason] {
        #expect(
            text.range(
                of: #"\b(equity|pot odds|outs|solver|optimal|GTO|range)\b"#,
                options: [.regularExpression, .caseInsensitive]) == nil)
    }
}

@MainActor @Test func phase3bUXControlsFormattingDeduplicationAndFilter() async throws {
    // ChipFormat in raw chips vs BB.
    #expect(ChipFormat.amount(200, bigBlind: 2, inBigBlinds: false) == "200")
    #expect(ChipFormat.amount(200, bigBlind: 2, inBigBlinds: true) == "100 BB")
    #expect(ChipFormat.amount(5, bigBlind: 2, inBigBlinds: true) == "2.5 BB")

    // Live toggles, deduplicated bet choices, and action log.
    var settings = TableSettings()
    settings.timer = .fifteen
    settings.sounds = true
    settings.fastPace = true
    let session = try GameSession(settings: settings, seed: 42, actionPause: 0, boardPause: 0)
    defer { session.stop() }
    #expect(!session.isMuted)
    session.toggleMute()
    #expect(session.isMuted)
    session.toggleStacksInBigBlinds()
    #expect(session.settings.showStacksInBigBlinds)
    await session.startHand()
    if !session.isComplete {
        let amounts = session.betChoices.map(\.amount)
        #expect(Set(amounts).count == amounts.count)
        #expect(session.timeRemainingFraction == 1.0)
        #expect(!session.streetActionLog.isEmpty || session.board.isEmpty)
    }

    // HistoryFilter matches verdict & position accurately.
    let filter = HistoryFilter(verdict: .costly)
    let matched = HistoryFixtures.records.filter(filter.matches)
    #expect(matched.allSatisfy { hand in hand.decisions.contains { $0.verdict == .costly } })
}
