import Foundation
import PokerCore
@testable import PokerUI
import Testing

private enum TestLimits {
    static let hands = 500
    static let decisions = 1_000
    static let seeds = 100
    static let startingTotal = TableSettings().startingStack * TableRules.trainerSeats
}

@MainActor private func settings(timer: DecisionTimer = .off, coach: CoachLevel = .off) -> TableSettings {
    var result = TableSettings()
    result.timer = timer
    result.coach = coach
    return result
}
@MainActor private func finish(_ session: GameSession) async throws {
    var steps = 0
    while !session.isComplete {
        steps += 1
        try #require(steps < TestLimits.decisions)
        try #require(session.errorMessage == nil)
        let legal = try #require(session.humanLegalActions)
        await session.act(legal.canCheck ? .check : legal.callAmount != nil ? .call : .fold)
        if session.reviewPresented { await session.continueAfterReview() }
    }
}
private func randomAction(_ legal: LegalActions, using generator: inout SeededGenerator) -> PlayerAction {
    var choices: [PlayerAction] = []
    if legal.canFold { choices.append(.fold) }
    if legal.canCheck { choices.append(.check) }
    if legal.callAmount != nil { choices.append(.call) }
    if let range = legal.betRange { choices.append(.bet(Int.random(in: range, using: &generator))) }
    if let range = legal.raiseRange { choices.append(.raise(to: Int.random(in: range, using: &generator))) }
    return choices.randomElement(using: &generator)!
}

@MainActor @Test func fullHandRevealsShowdownAndConservesChips() async throws {
    let session = try GameSession(settings: settings(), seed: 17, actionPause: 0, boardPause: 0)
    await session.startHand()
    #expect(session.mostRecentStartingHand.count == PokerRules.holeCards)
    try await finish(session)
    #expect(!session.result.isEmpty)
    #expect(session.pot == 0)
    #expect(session.seats.reduce(0) { $0 + $1.stack } == TestLimits.startingTotal)
    #expect(session.actingSeat == nil)
    for (seat, cards) in session.winningCards {
        #expect(cards.count == PokerRules.cardsPerHand)
        #expect(Set(cards).isSubset(of: Set(session.seats[seat].cards + session.board)))
    }
    session.stop()
}

@MainActor @Test func fiveHundredHandsNeverStallAndAllOfferedSizesAreLegal() async throws {
    let session = try GameSession(settings: settings(), seed: 0xF00D, actionPause: 0, boardPause: 0)
    var random = SeededGenerator(seed: 0xBEEF)
    var total = TestLimits.startingTotal
    var sawBet = false
    var sawRaise = false
    var sawShortStack = false
    for hand in 0..<TestLimits.hands {
        if session.needsTopUp {
            session.topUp()
            total += TableSettings().startingStack
        }
        total += session.seats.filter { $0.id != 0 && $0.stack == 0 }.count * TableSettings().startingStack
        await session.startHand()
        var decisions = 0
        while !session.isComplete {
            decisions += 1
            try #require(decisions < TestLimits.decisions, "Stalled on hand \(hand)")
            try #require(session.errorMessage == nil)
            try #require(session.isHumanTurn)
            let legal = try #require(session.humanLegalActions)
            sawBet = sawBet || legal.betRange != nil
            sawRaise = sawRaise || legal.raiseRange != nil
            sawShortStack = sawShortStack || session.seats[0].stack < TableSettings().startingStack
            for choice in session.betChoices {
                let action = try #require(session.wagerAction(amount: choice.amount))
                #expect(legal.contains(action))
            }
            if let range = session.wagerRange {
                #expect(legal.contains(try #require(session.wagerAction(amount: Int.min))))
                #expect(legal.contains(try #require(session.wagerAction(amount: Int.max))))
                #expect(legal.contains(try #require(session.wagerAction(amount: range.upperBound))))
            }
            #expect(session.seats.reduce(session.pot) { $0 + $1.stack } == total)
            #expect(session.seats.allSatisfy { $0.stack >= 0 })
            // Opponent private cards cannot leak before showdown.
            for seat in session.seats where seat.id != 0 { #expect(seat.cards.isEmpty) }
            await session.act(randomAction(legal, using: &random))
        }
        #expect(session.seats.reduce(0) { $0 + $1.stack } == total)
        #expect(session.pot == 0)
    }
    #expect(sawBet && sawRaise && sawShortStack)
    session.stop()
}

@MainActor @Test func shortAllInSizesAreClampedToSingletonRange() async throws {
    let shortStack = 3
    let session = try GameSession(
        settings: settings(), seed: 4, actionPause: 0, boardPause: 0,
        initialStacks: [shortStack, 200, 200, 200, 200, 200], initialButton: 3)
    await session.startHand()  // Human acts first under the gun, facing the two-chip blind.
    let range = try #require(session.humanLegalActions?.raiseRange)
    #expect(range == shortStack...shortStack)
    #expect(session.betChoices == [BetChoice(label: "All-in", amount: shortStack)])
    await session.act(try #require(session.wagerAction(amount: Int.max)))
    #expect(session.isComplete)
    #expect(session.errorMessage == nil)
    session.stop()
}

// Time is advanced by the test, while automatic polling remains suspended and cancellable.
private final class ManualTime: @unchecked Sendable {
    private let lock = NSLock()
    private var instant: TimeInterval = 0
    func now() -> TimeInterval { lock.withLock { instant } }
    func advance(_ seconds: TimeInterval) { lock.withLock { instant += seconds } }
    var clock: SessionClock {
        SessionClock(now: { self.now() }, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) })
    }
}

@MainActor @Test func deadlineFoldsFacingBetAndDoesNotRunOnOpponentTurns() async throws {
    let time = ManualTime()
    let session = try GameSession(
        settings: settings(timer: .eight), seed: 3, actionPause: 0, boardPause: 0, clock: time.clock, initialButton: 3)
    #expect(session.timeRemaining == nil)
    await session.startHand()
    #expect(session.timeRemaining == DecisionTimer.eight.rawValue)
    #expect(session.humanLegalActions?.canCheck == false)
    time.advance(7)
    #expect(await session.updateTimer() == false)
    #expect(session.timeRemaining == 1)
    time.advance(1)
    #expect(await session.updateTimer())
    #expect(session.seats[0].folded)
    #expect(session.timeRemaining == nil)
    #expect(session.isComplete)
    session.stop()
}

@MainActor @Test func deadlineChecksWhenCheckingIsFree() async throws {
    var exercised = false
    for seed in 0..<TestLimits.seeds where !exercised {
        let time = ManualTime()
        let session = try GameSession(
            settings: settings(timer: .eight), seed: UInt64(seed), actionPause: 0, boardPause: 0, clock: time.clock)
        await session.startHand()
        var steps = 0
        while !session.isComplete && !exercised {
            steps += 1
            try #require(steps < TestLimits.decisions)
            if session.humanLegalActions?.canCheck == true {
                time.advance(Double(DecisionTimer.eight.rawValue))
                #expect(await session.updateTimer())
                #expect(!session.seats[0].folded)
                exercised = true
            } else {
                await session.act(.call)
            }
        }
        session.stop()
    }
    #expect(exercised)
}

@MainActor @Test func dealerAndHumanPositionRotateAcrossAllSixSeats() async throws {
    let session = try GameSession(settings: settings(), seed: 78, actionPause: 0, boardPause: 0)
    var positions = Set<Position>()
    for index in 0..<TableRules.trainerSeats {
        if session.needsTopUp { session.topUp() }
        await session.startHand()
        #expect(session.dealerSeat == index)
        positions.insert(session.seats[0].position)
        try await finish(session)
    }
    #expect(positions.count == TableRules.trainerSeats)
    #expect(positions.contains(.button) && positions.contains(.bigBlind))
    session.stop()
}

@MainActor @Test func bustedHumanMustTopUpBeforeAnotherDeal() async throws {
    var exercised = false
    for seed in 0..<TestLimits.seeds where !exercised {
        let session = try GameSession(
            settings: settings(), seed: UInt64(seed), actionPause: 0, boardPause: 0,
            initialStacks: [1, 200, 200, 200, 200, 200], initialButton: 4)
        await session.startHand()
        try await finish(session)
        if session.needsTopUp {
            let before = session.seats.reduce(0) { $0 + $1.stack }
            let hand = session.handNumber
            await session.startHand()
            #expect(session.handNumber == hand)
            session.topUp()
            #expect(session.seats[0].stack == TableSettings().startingStack)
            #expect(!session.needsTopUp)
            #expect(session.seats.reduce(0) { $0 + $1.stack } == before + TableSettings().startingStack)
            session.topUp()  // No repeated credit.
            #expect(session.seats[0].stack == TableSettings().startingStack)
            await session.startHand()
            #expect(session.handNumber == hand + 1)
            exercised = true
        }
        session.stop()
    }
    #expect(exercised)
}

@MainActor @Test func coachingPauseResumesAndAfterHandReviewDoesNotRepeat() async throws {
    let session = try GameSession(settings: settings(coach: .afterHand), seed: 7, actionPause: 0, boardPause: 0)
    await session.startHand()
    try await finish(session)
    #expect(session.review != nil)
    if session.reviewPresented { await session.continueAfterReview() }
    #expect(!session.reviewPresented)
    session.stop()
    let decisions = try GameSession(
        settings: settings(coach: .everyDecision), seed: 7, actionPause: 0, boardPause: 0, initialButton: 3)
    await decisions.startHand()
    await decisions.act(.fold)
    #expect(decisions.reviewPresented)
    await decisions.continueAfterReview()
    #expect(decisions.isComplete)
    decisions.stop()
}

@MainActor @Test func settingsRoundTripAndStrongestUsesSolidAtStrongSkill() throws {
    let suite = "PokerUITests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SettingsStore(defaults: defaults)
    store.settings.timer = .thirty
    store.settings.opponents[0].name = "New name"
    store.settings.setStrongestTable(true)
    let loaded = SettingsStore(defaults: defaults)
    #expect(loaded.settings == store.settings)
    #expect(
        loaded.settings.opponents.allSatisfy {
            $0.personality == .solid && $0.skill == .strong && $0.styleLabel == "Strong"
        })
    loaded.settings.setStrongestTable(false)
    #expect(!loaded.settings.strongestTable)
    #expect(loaded.settings.opponents[0].name == "New name")
}

@MainActor @Test func liveAdviceUsesStatedRangesAndIsClearedAfterActing() async throws {
    // A raise before the flop and every post-flop decision get one estimate.
    // An unraised pot before the flop remains a chart-only starting-hand question.
    var checked = false
    for seed in UInt64(1)...UInt64(TestLimits.seeds) where !checked {
        let session = try GameSession(
            settings: settings(coach: .afterHand), seed: seed, actionPause: 0, boardPause: 0, initialButton: 3)
        await session.startHand()
        var steps = 0
        while !session.isComplete, !checked, steps < TestLimits.decisions, let legal = session.humanLegalActions {
            steps += 1
            let facesRealBet =
                legal.callAmount != nil
                && !(session.board.isEmpty && (session.seats.map(\.currentBet).max() ?? 0) <= TableSettings.bigBlind)
            if facesRealBet {
                let timeout = ContinuousClock.now.advanced(by: .seconds(5))
                while session.advice == nil && ContinuousClock.now < timeout {
                    try await Task.sleep(for: .milliseconds(10))
                }
                let advice = try #require(session.advice)
                #expect((0...1).contains(advice.equity))
                #expect((0...1).contains(advice.price))
                #expect(
                    advice.assumption.hasPrefix("Against the hands ")
                        || advice.assumption.hasPrefix("Against the stronger hands "))
                #expect(advice.verdict.contains("You pay \(legal.callAmount!) to win"))
                for text in [advice.assumption, advice.verdict] {
                    #expect(
                        text.range(
                            of: #"\b(equity|pot odds|outs|solver|optimal|GTO|range)\b"#,
                            options: [.regularExpression, .caseInsensitive]) == nil)
                }
                await session.act(.fold)
                #expect(session.advice == nil)
                checked = true
            } else {
                try await Task.sleep(for: .milliseconds(30))
                if session.board.isEmpty { #expect(session.advice == nil) }
                await session.act(legal.canCheck ? .check : .call)
            }
            if session.reviewPresented { await session.continueAfterReview() }
        }
        session.stop()
    }
    #expect(checked, "No seed produced a real bet to call")
}

@MainActor @Test func leavingDuringAnOpponentPauseStopsFurtherActions() async throws {
    let pause = 0.02
    let session = try GameSession(settings: settings(), seed: 40, actionPause: pause, boardPause: 0)
    let deal = Task { await session.startHand() }
    while !session.isRunning { await Task.yield() }
    let before = session.snapshot
    session.stop()
    await deal.value
    #expect(session.snapshot == before)
    #expect(session.advice == nil && session.timeRemaining == nil)
}

@MainActor @Test func threeHundredCoachedHandsKeepEveryDecisionLegalAndConserveChips() async throws {
    let hands = 300
    let session = try GameSession(
        settings: settings(coach: .everyDecision), seed: 0xC0AC4, actionPause: 0, boardPause: 0)
    var random = SeededGenerator(seed: 0xDEC1510)
    var total = TestLimits.startingTotal
    var sawChance = false
    var sawUnbetChance = false
    for hand in 0..<hands {
        if session.needsTopUp {
            session.topUp()
            total += TableSettings().startingStack
        }
        total += session.seats.filter { $0.id != 0 && $0.stack == 0 }.count * TableSettings().startingStack
        let startingHuman = session.seats[0].stack
        await session.startHand()
        #expect(session.handReview.isEmpty)
        var decisions = 0
        while !session.isComplete {
            decisions += 1
            try #require(decisions < TestLimits.decisions, "Stalled on coached hand \(hand)")
            try #require(session.errorMessage == nil)
            let legal = try #require(session.humanLegalActions)
            let cards = session.seats[0].cards
            let board = session.board
            let action = randomAction(legal, using: &random)
            let shownChance = session.advice?.equity
            await session.act(action)  // Deliberately act without waiting for the asynchronous calculation.
            try #require(session.reviewPresented)
            let review = try #require(session.review)
            #expect(session.handReview.count == decisions)
            #expect(review.cards == cards && review.board == board)
            #expect(review.grade.options.filter(\.isPlayedAction).map(\.option.action) == [action])
            for row in review.grade.options { #expect(legal.contains(row.option.action)) }
            if let shownChance { #expect(review.grade.chanceToWin == shownChance) }
            if !board.isEmpty || review.spot.preflopRaiseCount > 0 {
                #expect(review.grade.chanceToWin != nil)
                #expect(!review.grade.assumption.isEmpty)
                sawChance = true
                if !board.isEmpty && legal.canCheck { sawUnbetChance = true }
            } else {
                #expect(review.grade.chanceToWin == nil)
            }
            #expect(session.seats.reduce(session.pot) { $0 + $1.stack } == total)
            await session.continueAfterReview()
        }
        #expect(session.handReview.map(\.id) == session.handReview.map(\.id).sorted())
        #expect(Set(session.handReview.map(\.id)).count == decisions)
        #expect(session.seats.reduce(0) { $0 + $1.stack } == total)
        #expect(session.handNetResult == session.seats[0].stack - startingHuman)
    }
    #expect(sawChance && sawUnbetChance)
    session.stop()
}

@MainActor @Test func coachOnRequestGradesButNeverPopsUp() async throws {
    let session = try GameSession(settings: settings(), seed: 7, actionPause: 0, boardPause: 0)
    await session.startHand()
    try await finish(session)
    // The coach watched every decision but showed nothing on its own.
    #expect(!session.handReview.isEmpty)
    #expect(!session.reviewPresented)
    session.stop()
}

@MainActor @Test func liveChanceAndStoredGradeShareTheExactEstimate() async throws {
    let session = try GameSession(settings: settings(coach: .everyDecision), seed: 7, actionPause: 0, boardPause: 0)
    await session.startHand()
    var checked = 0
    var steps = 0
    while !session.isComplete {
        steps += 1
        try #require(steps < TestLimits.decisions)
        let legal = try #require(session.humanLegalActions)
        let expectsChance =
            !session.board.isEmpty || (session.seats.map(\.currentBet).max() ?? 0) > TableSettings.bigBlind
        if expectsChance {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while session.advice == nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            let live = try #require(session.advice)
            await session.act(legal.canCheck ? .check : .call)
            let review = try #require(session.review)
            #expect(review.grade.chanceToWin == live.equity)
            #expect(review.grade.assumption == live.assumption)
            #expect(review.spot.estimatedOpponentCount == live.opponentCount)
            checked += 1
        } else {
            await session.act(legal.canCheck ? .check : .call)
        }
        if session.reviewPresented { await session.continueAfterReview() }
    }
    #expect(checked > 0)
    session.stop()
}

@MainActor @Test func coachedTimeoutKeepsHeadlineAndNeverAwardsWellPlayed() async throws {
    let time = ManualTime()
    let session = try GameSession(
        settings: settings(timer: .eight, coach: .everyDecision), seed: 3,
        actionPause: 0, boardPause: 0, clock: time.clock, initialButton: 3)
    await session.startHand()
    time.advance(Double(DecisionTimer.eight.rawValue))
    #expect(await session.updateTimer())
    let review = try #require(session.review)
    #expect(review.grade.headline.hasPrefix("Time ran out"))
    #expect(review.grade.verdict != .wellPlayed)
    #expect(session.handReview.count == 1)
    session.stop()
}

@MainActor @Test func afterHandRetainsOrderedDecisionsAndNaturalSummary() async throws {
    let session = try GameSession(settings: settings(coach: .afterHand), seed: 7, actionPause: 0, boardPause: 0)
    await session.startHand()
    var decisions = 0
    while !session.isComplete {
        decisions += 1
        try #require(decisions < TestLimits.decisions)
        #expect(!session.reviewPresented)
        let legal = try #require(session.humanLegalActions)
        await session.act(legal.canCheck ? .check : .call)
        #expect(session.handReview.count == decisions)
    }
    #expect(session.reviewPresented)
    #expect(session.handReview.count == decisions)
    #expect(CoachView.summary([]) == "No decisions this hand.")
    #expect(CoachView.summary([PreviewData.review]) == "1 decision: 1 well played.")
    #expect(CoachView.summary(PreviewData.handReviews) == "2 decisions: 1 well played, 1 costly.")
    await session.continueAfterReview()
    #expect(!session.reviewPresented)
    session.stop()
}

@MainActor @Test func coachingPreservesInputGuardAndRejectsOverlappingTaps() async throws {
    let time = ManualTime()
    let session = try GameSession(
        settings: settings(coach: .everyDecision), seed: 7,
        actionPause: 0, boardPause: 0, clock: time.clock, initialButton: 3, inputGuard: GameSession.Timing.inputGuard)
    await session.startHand()
    let before = session.snapshot
    await session.act(.call)
    #expect(session.snapshot == before && session.handReview.isEmpty)
    time.advance(GameSession.Timing.inputGuard)
    let firstTap = Task { await session.act(.call) }
    let secondTap = Task { await session.act(.call) }
    await firstTap.value
    await secondTap.value
    #expect(session.handReview.count == 1)
    #expect(session.reviewPresented)
    await session.continueAfterReview()
    if !session.isComplete {
        let next = session.snapshot
        await session.act(session.humanLegalActions?.canCheck == true ? .check : .call)
        #expect(session.snapshot == next)
    }
    session.stop()
}

// What the readout concludes about a call must match the grade the coach gives that call.
// Seen on the phone before this test existed: "a call makes sense" followed by "Costly".
@MainActor @Test func readoutConclusionMatchesTheCoachGradeForACall() async throws {
    let wanted = 25
    var compared = 0
    var sawFold = false
    var sawCall = false
    for seed in UInt64(1)...UInt64(TestLimits.seeds) where compared < wanted {
        let session = try GameSession(
            settings: settings(coach: .afterHand), seed: seed, actionPause: 0, boardPause: 0, initialButton: 3)
        await session.startHand()
        var steps = 0
        while !session.isComplete, compared < wanted, steps < TestLimits.decisions,
            let legal = session.humanLegalActions
        {
            steps += 1
            let facesRealBet =
                legal.callAmount != nil
                && !(session.board.isEmpty && (session.seats.map(\.currentBet).max() ?? 0) <= TableSettings.bigBlind)
            guard facesRealBet else {
                await session.act(legal.canCheck ? .check : .call)
                continue
            }
            // Wait for the readout itself, not for a length of time: a busy machine must not fail this.
            await session.adviceTask?.value
            guard let text = session.advice?.verdict else {
                await session.act(.call)
                continue
            }
            await session.act(.call)
            let verdict = try #require(session.handReview.last).grade.verdict
            if text.contains("a call makes sense") {
                #expect(verdict != .costly, "seed \(seed): \(text)")
                sawCall = true
            } else if text.contains("fold makes sense") || text.contains("Standard play is to fold") {
                #expect(verdict == .costly, "seed \(seed): \(text)")
                sawFold = true
            } else {
                #expect(text.contains("close") || text.contains("raise"), "seed \(seed): \(text)")
                #expect(text.contains("raise") || verdict != .costly, "seed \(seed): \(text)")
            }
            compared += 1
        }
        session.stop()
    }
    #expect(compared == wanted && sawCall && sawFold, "compared \(compared), call \(sawCall), fold \(sawFold)")
}

@MainActor @Test func onRequestCoachWatchesQuietlyAndShowsWhenAsked() async throws {
    // Button on seat 3 puts you under the gun, first to act before the flop.
    let session = try GameSession(
        settings: settings(coach: .off), seed: 4, actionPause: 0, boardPause: 0, initialButton: 3)
    defer { session.stop() }
    await session.startHand()
    // Watching, but nothing shows until you ask.
    #expect(session.preview(wager: nil) == nil)
    #expect(session.coachNotes.isEmpty)
    #expect(session.revealCoach())
    #expect(session.preview(wager: nil) != nil)
    await session.act(.fold)
    // No review pops up, the decision was still graded, and the review opens when asked.
    #expect(!session.reviewPresented)
    #expect(session.isComplete)
    #expect(session.handReview.count == 1)
    #expect(!session.coachRevealed)
    session.openHandReview()
    #expect(session.reviewPresented)
}
