import Foundation
import PokerCore
@testable import PokerUI
import Testing

@MainActor @Test func chatRequestUsesTheCachedPromptLowEffortAndRefusalFallback() throws {
    let body = try CoachChat.body([["role": "user", "content": "Why fold?"]])
    let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(json["model"] as? String == "claude-opus-5-5")
    #expect((json["output_config"] as? [String: Any])?["effort"] as? String == "low")
    #expect(json["fallbacks"] as? String == "default")
    let system = try #require((json["system"] as? [[String: Any]])?.first)
    #expect((system["cache_control"] as? [String: Any])?["type"] as? String == "ephemeral")
    // Sampling settings are rejected by the API version the app sends.
    #expect(json["temperature"] == nil)
}

/// The brief is everything the chat model knows: what you can see and the coach's own numbers, never
/// an opponent's hidden cards, and none of the jargon the app keeps out of its copy.
@MainActor @Test func tableBriefCarriesTheCoachNumbersAndNoHiddenCards() async throws {
    var settings = TableSettings()
    settings.timer = .off
    settings.coach = .everyDecision
    settings.sounds = false
    var briefs = 0
    for seed in UInt64(1)...3 {
        let session = try GameSession(settings: settings, seed: seed, actionPause: 0, boardPause: 0)
        defer { session.stop() }
        for _ in 0..<4 {
            await session.startHand()
            while !session.isComplete {
                let legal = try #require(session.humanLegalActions)
                await session.adviceTask?.value
                let brief = session.tableBrief
                briefs += 1
                #expect(brief.contains("It is your turn."))
                #expect(brief.contains("Your best hand right now") || session.board.isEmpty)
                let hidden = session.engine.snapshot(for: 1).seats[1].holeCards
                if session.seats[1].cards.isEmpty, hidden.count == 2 {
                    #expect(!brief.contains(hidden.map(\.spokenLabel).joined(separator: " and ")))
                }
                // "Outs" left the banned list on 2026-12-14: the player asked to see them, and the brief
                // defines the word where it first appears.
                if let outs = session.heroOuts, !session.seats[0].folded {
                    #expect(brief.contains(outs.outs == 0 ? "Your outs: none" : "Your outs (unseen cards"))
                }
                for banned in ["equity", "pot odds", "solver", " range", "gto"] {
                    #expect(!brief.lowercased().contains(banned), "\(banned): \(brief)")
                }
                if session.decisionSpot.map(CoachGrader.canPreview) == true {
                    #expect(brief.contains("Coach's grade for each choice:"))
                }
                await session.act(legal.canCheck ? .check : legal.callAmount != nil ? .call : .fold)
                if session.reviewPresented { await session.continueAfterReview() }
            }
            #expect(session.tableBrief.contains("Graded decision 1 this hand"))
            if session.needsTopUp { session.topUp() }
        }
    }
    #expect(briefs > 10)
}

@MainActor @Test func chatDepthModelAndTablePruningWorkCleanly() throws {
    let messages: [[String: Any]] = [
        ["role": "user", "content": "<table>\nOLD TABLE\n</table>\n\nFirst question?"],
        ["role": "assistant", "content": [["type": "text", "text": "First answer."]]],
        ["role": "user", "content": "<table>\nNEW TABLE\n</table>\n\nSecond question?"],
    ]
    let pruned = CoachChat.pruneSupersededTables(in: messages)
    #expect(pruned[0]["content"] as? String == "First question?")
    #expect((pruned[2]["content"] as? String)?.contains("NEW TABLE") == true)
    let advancedBody = try CoachChat.body(pruned, depth: .advanced, model: "claude-sonnet-4-6")
    let json = try #require(try JSONSerialization.jsonObject(with: advancedBody) as? [String: Any])
    #expect(json["model"] as? String == "claude-sonnet-4-6")
    let systemText = ((json["system"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    #expect(systemText.contains("SPR") && systemText.contains("MDF"))
}
