import Foundation
import Observation
import PokerCore
import Security

/// The Claude API key for the chat coach, kept in the iPhone's Keychain (never in settings files or logs).
enum CoachKey {
    private static let service = "PokerTrainer.coachChat"
    private static let account = "anthropic-api-key"

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        delete()
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecValueData as String: Data(key.utf8),
            // Stays on this device: not synced and not in backups.
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// A conversation with the chat coach. Each question goes to Claude with a fresh plain-text picture of
/// the table (`GameSession.tableBrief`), so the chances, prices and grades in the answer are the game's
/// own numbers, never the model's arithmetic.
@MainActor @Observable
final class CoachChat {
    struct Line: Identifiable, Equatable {
        enum Role { case you, coach, problem }
        let id = UUID()
        let role: Role
        let text: String
    }

    private(set) var lines: [Line] = []
    private(set) var waiting = false
    var hasKey: Bool = CoachKey.load() != nil
    /// The hand this conversation is about; a new hand starts a new conversation.
    var handNumber = 0

    /// The conversation as the API sees it. Only ever appended to: each assistant turn goes back exactly
    /// as it came, because the model's thinking blocks are only valid in an unedited history.
    @ObservationIgnored private var history: [[String: Any]] = []

    nonisolated static let defaultModel = "claude-opus-5-5"
    nonisolated static let model = defaultModel
    nonisolated static let availableModels: [(id: String, label: String)] = [
        ("claude-opus-5-5", "Opus 5.5 (deepest)"),
        ("claude-sonnet-4-6", "Sonnet 4.6 (fast)"),
        ("claude-haiku-4-5", "Haiku 4.5 (lightest)"),
    ]
    nonisolated static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    /// Answers are a few short paragraphs; this leaves room for the model's thinking as well.
    static let maxTokens = 4000
    /// Seconds before a question is given up on; low effort usually answers in a few.
    nonisolated static let timeout: TimeInterval = 90

    static let systemPrompt = systemPrompt(for: .plainEnglish)

    static func systemPrompt(for depth: CoachDepth) -> String {
        let base = """
            You are a patient, friendly poker coach sitting beside a player during a hand of no-limit Texas \
            hold'em in a practice app. Every question arrives with a picture of the table taken from the game itself, \
            inside <table> tags. Its numbers are exact (outs, chance to win, price to call, stack-to-pot ratio, \
            and the coach's grades): use them as given and never count outs or work out a chance yourself. You may \
            explain how a number was worked out. When the player has outs, lead with them: which cards help, the \
            chance to hit one, and how that compares with the price to call. \
            Talk briefly: two to five short sentences unless they ask for more. \
            Point out what they might be missing, as a coach looking over their shoulder would. \
            When your advice differs from the coach's grades in the table, say so and explain the trade-off. \
            You only know what the player can see: never guess another player's hidden cards as fact. \
            If a question is not about this game or poker, answer briefly and kindly steer back.
            """
        switch depth {
        case .plainEnglish:
            return base + """
                 Use the app's words, not poker jargon: say "chance to win" (never equity), "price to call" (never pot odds), \
                "outs" for unseen cards that improve their hand, "the hands they usually play" (never range). Do not use the \
                words solver, GTO, EV, c-bet or dominated. Explain any poker term the first time you use it.
                """
        case .clubRegular:
            return base + """
                 The player is comfortable with club-regular vocabulary: you may use equity, pot odds, range, SPR, \
                c-bet, outs, and implied odds naturally, keeping explanations practical and direct.
                """
        case .advanced:
            return base + """
                 The player wants sharp, advanced coaching: you may discuss EV in big blinds, solver frequencies, \
                range advantage, nut advantage, polarization, blockers, SPR, and MDF directly alongside the game's numbers.
                """
        }
    }

    /// Removes superseded <table>...</table> blocks from earlier user turns so multi-turn chats do not
    /// re-send stale table snapshots while leaving assistant blocks (including thinking blocks) intact.
    static func pruneSupersededTables(in messages: [[String: Any]]) -> [[String: Any]] {
        guard messages.count > 1 else { return messages }
        let lastUserIndex = messages.lastIndex { ($0["role"] as? String) == "user" }
        return messages.enumerated().map { index, message in
            guard index != lastUserIndex, (message["role"] as? String) == "user",
                let content = message["content"] as? String,
                let start = content.range(of: "<table>"),
                let end = content.range(of: "</table>")
            else { return message }
            var stripped = content
            stripped.removeSubrange(start.lowerBound..<end.upperBound)
            let cleaned = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            var updated = message
            updated["content"] = cleaned.isEmpty ? content : cleaned
            return updated
        }
    }

    func reset() {
        lines = []
        history = []
        waiting = false
    }

    func saveKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        hasKey = CoachKey.save(trimmed)
    }

    func removeKey() {
        CoachKey.delete()
        hasKey = false
    }

    func ask(_ question: String, table: String, depth: CoachDepth = .plainEnglish, model: String = defaultModel) async {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !waiting else { return }
        guard let key = CoachKey.load() else {
            hasKey = false
            return
        }
        lines.append(Line(role: .you, text: text))
        let user: [String: Any] = ["role": "user", "content": "<table>\n\(table)\n</table>\n\n\(text)"]
        waiting = true
        defer { waiting = false }
        do {
            let payload = Self.pruneSupersededTables(in: history + [user])
            let body = try Self.body(payload, depth: depth, model: model)
            let (answer, contentData) = try await Self.send(body, key: key)
            guard let content = try JSONSerialization.jsonObject(with: contentData) as? [Any] else {
                throw ChatError.unreadable
            }
            history.append(user)
            history.append(["role": "assistant", "content": content])
            lines.append(Line(role: .coach, text: answer))
        } catch let error as ChatError {
            lines.append(Line(role: .problem, text: error.message))
            if case .badKey = error { hasKey = false }
        } catch {
            lines.append(Line(role: .problem, text: "Couldn't reach the coach. Check your connection and try again."))
        }
    }

    /// Instant local answers that work offline and without an API key.
    enum OfflineTopic: String, CaseIterable, Identifiable {
        case whyGrade = "Why this grade?"
        case whatBeatsMe = "What beats me?"
        case myOuts = "What are my outs?"
        case betBigger = "What if I bet bigger?"
        var id: String { rawValue }
    }

    func askOffline(_ topic: OfflineTopic, answer: String) {
        lines.append(Line(role: .you, text: topic.rawValue))
        lines.append(Line(role: .coach, text: answer))
    }

    static func offlineAnswer(for topic: OfflineTopic, session: GameSession) -> String {
        switch topic {
        case .whyGrade:
            if let last = session.handReview.last {
                var parts = [
                    "\(last.grade.headline) — graded \(last.grade.verdict.rawValue).",
                    last.grade.rule.title,
                ]
                if let why = last.grade.why.first { parts.append(why) }
                if let solver = last.grade.solverAdvice, session.settings.coachDepth != .plainEnglish {
                    parts.append(
                        String(
                            format: "Solver check: %@ (%.0f%%) · EV loss %.2f BB.",
                            solver.bestActionLabel, solver.bestFrequency * 100, solver.evLossBB))
                }
                return parts.joined(separator: " ")
            }
            if let spot = session.decisionSpot, let first = CoachGrader.previewOptions(spot: spot).first?.grade {
                return "\(first.baseline.title). \(first.baseline.reason)"
            }
            return
                "No graded decision yet in this hand. Once you make a move or face a decision, the coach's breakdown will appear here."
        case .whatBeatsMe:
            if session.board.isEmpty {
                return "No community cards are out yet. Higher pairs and stronger kickers start ahead before the flop."
            }
            if let spot = session.decisionSpot, let comparison = CoachExplanation.comparison(spot) {
                return "\(comparison.aheadSentence) \(comparison.behindSentence)"
            }
            let hero = session.seats[TableSettings.humanSeat].cards
            let handText = HandWording.strength(hero: hero, board: session.board)
            return "\(handText) Watch for higher pairs, two pair, straights, or flushes if the board connects."
        case .myOuts:
            guard let outs = session.heroOuts else {
                return session.board.isEmpty
                    ? "Outs are counted after the flop, once three community cards are on the board."
                    : "All five board cards are out (or you have folded), so no more cards are coming."
            }
            if outs.outs == 0 {
                return "You have no outs that improve your hand category on the next card."
            }
            let groups = outs.groups.map { "\($0.cards.count) for \($0.phrase) (\($0.which))" }.joined(separator: ", ")
            var text =
                "You have \(outs.outs) outs: \(groups). Chance to hit on the next card: \(ChanceWording.percent(outs.nextCard))"
            if let byRiver = outs.byRiver { text += " (\(ChanceWording.percent(byRiver)) by the river)" }
            return text + "."
        case .betBigger:
            guard let spot = session.decisionSpot else {
                return "It is not your turn right now. Ask again when you have a bet or raise decision."
            }
            let options = CoachGrader.previewOptions(spot: spot)
            if !options.isEmpty {
                let summary = options.map { "\($0.label): \($0.grade.verdict.rawValue)" }.joined(separator: " · ")
                return
                    "Nearby options right now — \(summary). Bigger bets charge draws and get paid by callers, while smaller bets keep weaker hands in."
            }
            return
                "Bet bigger on wet boards with draws or against players who call too much; bet smaller on dry boards when weaker hands fold easily."
        }
    }

    enum ChatError: Error {
        case badKey, busy, refused
        case server(Int, String)
        case unreadable

        var message: String {
            switch self {
            case .badKey: "The coach's key was not accepted. Paste a new one to keep chatting."
            case .busy: "The coach is busy right now. Try again in a moment."
            case .refused: "The coach couldn't answer that one. Try asking another way."
            case .server(let code, let detail):
                "Something went wrong on the coach's side (error \(code)\(detail.isEmpty ? "" : ": \(detail)")). Try again."
            case .unreadable: "The coach's answer came back garbled. Try again."
            }
        }
    }

    /// The request body: model, effort, refusal fallback, the cached system prompt and the conversation.
    static func body(
        _ messages: [[String: Any]], depth: CoachDepth = .plainEnglish, model: String = defaultModel
    ) throws -> Data {
        let resolvedModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultModel : model
        let body: [String: Any] = [
            "model": resolvedModel,
            "max_tokens": maxTokens,
            // Chat at the table should be quick; low effort still thinks, briefly.
            "output_config": ["effort": "low"],
            // If the model declines a question, the API retries it on a fallback model inside the same call.
            "fallbacks": "default",
            "system": [["type": "text", "text": systemPrompt(for: depth), "cache_control": ["type": "ephemeral"]]],
            "messages": messages,
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    /// One Messages API call. Returns the answer's text and the assistant content (as JSON) for the history.
    nonisolated static func send(_ body: Data, key: String) async throws -> (String, Data) {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        // Must accompany the "fallbacks" field in `body`; the "default" form needs this dated version.
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: break
        case 401, 403: throw ChatError.badKey
        case 429, 529: throw ChatError.busy
        default:
            // The API's own message, so a problem with the request can be read off the screen.
            let detail =
                ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap {
                    ($0["error"] as? [String: Any])?["message"] as? String
                } ?? ""
            throw ChatError.server(status, String(detail.prefix(200)))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let content = json["content"] as? [Any]
        else { throw ChatError.unreadable }
        if json["stop_reason"] as? String == "refusal" { throw ChatError.refused }
        let text = content.compactMap { block -> String? in
            guard let item = block as? [String: Any], item["type"] as? String == "text" else { return nil }
            return item["text"] as? String
        }.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ChatError.unreadable }
        return (text, try JSONSerialization.data(withJSONObject: content))
    }
}
