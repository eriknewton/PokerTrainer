import Foundation
import PokerCore
@testable import PokerUI
import Testing

@MainActor private func coachedSession(seed: UInt64, button: Int = 0) throws -> GameSession {
    var settings = TableSettings()
    settings.timer = .off
    settings.coach = .everyDecision
    settings.sounds = false
    return try GameSession(settings: settings, seed: seed, actionPause: 0, boardPause: 0, initialButton: button)
}

@MainActor @Test func unopenedFirstDecisionPreviewsRaiseCallAndFoldThenGradesTheSame() async throws {
    // Button on seat 3 puts you under the gun, first to act before the flop.
    let session = try coachedSession(seed: 4, button: 3)
    defer { session.stop() }
    await session.startHand()
    let preview = try #require(session.preview(wager: nil))
    #expect(preview.lines.map(\.label) == ["Fold", "Call 2", "Raise to 5"])
    #expect(session.coachNotes.first == "5 players act after you")
    #expect(preview.detail.headline == "If you raise to 5")
    for line in preview.lines { #expect(session.previewVerdict(line.action) == line.verdict) }
    // The raise, shown last like its button, is the play the preview's rule and detail describe.
    let raise = try #require(preview.lines.last)
    await session.act(raise.action)
    let review = try #require(session.review)
    #expect(review.grade.verdict == raise.verdict)
    #expect(review.grade.rule == preview.rule)
}

/// The wired invariant: across real hands, whatever the preview or the call readout's sheet says a
/// play would be graded is the grade the coach gives once it is played.
@MainActor @Test func previewVerdictsMatchTheGradeAfterPlayingAcrossRealHands() async throws {
    var generator = SeededGenerator(seed: 17)
    var checked = 0
    var postflop = 0
    for seed in UInt64(1)...4 {
        let session = try coachedSession(seed: seed)
        defer { session.stop() }
        for _ in 0..<6 {
            await session.startHand()
            var steps = 0
            while !session.isComplete, steps < 40 {
                steps += 1
                try #require(session.errorMessage == nil)
                let legal = try #require(session.humanLegalActions)
                await session.adviceTask?.value
                var choice: (PlayerAction, CoachVerdict)?
                if let preview = session.preview(wager: nil) {
                    let line = preview.lines.randomElement(using: &generator)!
                    choice = (line.action, line.verdict)
                } else if legal.callAmount != nil, session.advice != nil, let detail = session.callDetail {
                    choice = (.call, CoachVerdict(rawValue: detail.verdict.rawValue)!)
                }
                if let (action, verdict) = choice {
                    await session.act(action)
                    #expect(session.review?.grade.verdict == verdict, "\(action)")
                    checked += 1
                    if !(session.review?.spot.context.board.isEmpty ?? true) { postflop += 1 }
                } else {
                    await session.act(legal.canCheck ? .check : .fold)
                }
                if session.reviewPresented { await session.continueAfterReview() }
            }
            if session.needsTopUp { session.topUp() }
        }
    }
    #expect(checked > 20)
    #expect(postflop > 0)
}
