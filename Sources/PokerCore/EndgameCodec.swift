import Foundation

/// Text boundary: must match Solver/PROTOCOL.md and Solver/endgame.
public enum EndgameCodec {
    /// Current wire contract, independent of app or native-library versions.
    public static let version = 1
    /// Wire precision and the smallest representable positive holding weight.
    public static let decimalPlaces = 4
    public static let minimumWeight = 0.0001
    /// The protocol permits a one-percent row-sum rounding discrepancy.
    public static let probabilityTolerance = 0.01
    private static let cardCharacters = 2  // One rank and one suit.
    private static let locale = Locale(identifier: "en_US_POSIX")
    // Unknown fields are ignored, including repeated extension fields from later versions.
    private static let knownKeys: Set<String> = [
        "version", "status", "error", "solved", "seconds", "iterations",
        "gap", "memory", "node", "actor", "actions", "first", "second", "strategy", "ev", "board", "pot", "stack",
        "line", "turnbet", "turnraise", "turndonk", "riverbet", "riverraise", "target", "threads",
    ]

    public static func encode(_ spot: EndgameSpot, tuning: EndgameTuning) throws -> String {
        guard [PokerRules.turnBoardCards, PokerRules.riverBoardCards].contains(spot.board.count),
            Set(spot.board).count == spot.board.count, spot.pot > 0, spot.stack > 0,
            tuning.seconds.isFinite, tuning.seconds > 0
        else { throw EndgameError.invalidValue("spot") }
        for action in spot.line {
            switch action {
            case .bet(let number), .raise(let number):
                guard number > 0, number <= spot.stack else { throw EndgameError.invalidValue("line") }
            case .allIn: throw EndgameError.invalidValue("line")  // aN is response-only in version 1.
            default: break
            }
        }
        var lines = [
            "version=\(version)", "board=" + spot.board.map(\.description).joined(),
            "pot=\(spot.pot)", "stack=\(spot.stack)",
            "first=" + (try handsText(spot.first)), "second=" + (try handsText(spot.second)),
            "line=" + spot.line.map(\.token).joined(separator: ","),
        ]
        if spot.board.count == PokerRules.turnBoardCards {
            lines += ["turnbet=\(tuning.turnBet)", "turnraise=\(tuning.turnRaise)"]
            if let donk = tuning.turnDonk, !donk.isEmpty { lines.append("turndonk=\(donk)") }
        }
        lines += [
            "riverbet=\(tuning.riverBet)", "riverraise=\(tuning.riverRaise)",
            "target=\(number(EndgameTuning.target))", "iterations=\(EndgameTuning.iterations)",
            "seconds=\(number(tuning.seconds))",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// Reads the spot portion of a request, useful for adapter checks and scripted engines.
    public static func decodeRequest(_ text: String) throws -> EndgameSpot {
        let fields = try fields(text)
        try checkVersion(fields)
        let board = try cards(required("board", fields))
        let pot = try integer("pot", fields)
        let stack = try integer("stack", fields)
        let line = try required("line", fields)
        let first = try hands(required("first", fields))
        let second = try hands(required("second", fields))
        let actions: [EndgameAction]
        if line.isEmpty {
            actions = []
        } else {
            actions = try line.split(separator: ",", omittingEmptySubsequences: false).map {
                try EndgameAction(token: String($0))
            }
        }
        let spot = EndgameSpot(board: board, pot: pot, stack: stack, first: first, second: second, line: actions)
        _ = try encode(spot, tuning: .init(seconds: decimal("seconds", fields)))
        return spot
    }

    public static func decode(_ text: String) throws -> EndgameAnswer {
        let fields = try fields(text)
        let status = try required("status", fields)
        if status == "error" { throw EndgameError.engine(fields["error"] ?? "") }
        guard status == EndgameStatus.ok.rawValue else { throw EndgameError.invalidValue("status") }
        try checkVersion(fields)
        guard let node = EndgameNode(rawValue: try required("node", fields)) else {
            throw EndgameError.invalidValue("node")
        }
        let solved = try required("solved", fields)
        guard solved == "0" || solved == "1" else { throw EndgameError.invalidValue("solved") }
        let first = try hands(required("first", fields))
        let second = try hands(required("second", fields))
        var actor: EndgameActor?
        var actions: [EndgameAction] = []
        var strategy: [EndgameStrategy] = []
        if node == .decision {
            guard !first.isEmpty, !second.isEmpty else { throw EndgameError.invalidValue("hands") }
            guard let side = EndgameActor(rawValue: try required("actor", fields)) else {
                throw EndgameError.invalidValue("actor")
            }
            actor = side
            actions = try required("actions", fields).split(separator: ",", omittingEmptySubsequences: false).map {
                try EndgameAction(token: String($0))
            }
            guard Set(actions.map(\.token)).count == actions.count else { throw EndgameError.invalidValue("actions") }
            let parsed = try strategyRows(fields, actionCount: actions.count)
            let evByMask = try expectedValueRows(fields, actionCount: actions.count)
            strategy = parsed.rows.map { row in
                let mask = row.cards.reduce(UInt64(0)) { $0 | $1.identityBit }
                return EndgameStrategy(
                    cards: row.cards, probabilities: row.probabilities, expectedValues: evByMask?[mask])
            }
            let seen = parsed.holdings
            let listed = side == .first ? first : second
            // Must match `strategy` in Solver/PROTOCOL.md: a row for every hand the actor started the street with,
            // which includes hands too unlikely here to be listed; every listed hand must have its row.
            guard !listed.isEmpty, Set(listed.map(\.mask)).isSubset(of: seen) else {
                throw EndgameError.invalidValue("strategy")
            }
        }
        return EndgameAnswer(
            status: .ok, node: node, actor: actor, actions: actions, first: first, second: second,
            strategy: strategy, seconds: try decimal("seconds", fields), rounds: try integer("iterations", fields),
            gap: try decimal("gap", fields), memory: try decimal("memory", fields), solved: solved == "1")
    }

    /// Rows must be unique and aligned with the actions to make sampling unambiguous.
    private static func strategyRows(_ fields: [String: String], actionCount: Int) throws
        -> (rows: [EndgameStrategy], holdings: Set<UInt64>)
    {
        var seen = Set<UInt64>()
        let strategy = try required("strategy", fields).split(separator: ";", omittingEmptySubsequences: false).map {
            row in
            let parts = row.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw EndgameError.invalidValue("strategy") }  // Hand and row.
            let hand = try hand(String(parts[0]))
            let mask = hand.reduce(UInt64(0)) { $0 | $1.identityBit }
            guard seen.insert(mask).inserted else { throw EndgameError.invalidValue("strategy") }
            let probabilities = try parts[1].split(separator: "/", omittingEmptySubsequences: false).map {
                raw -> Double in
                guard let number = Double(raw), number.isFinite, (0...1).contains(number) else {
                    throw EndgameError.invalidValue("strategy")
                }
                return number
            }
            guard probabilities.count == actionCount,
                abs(probabilities.reduce(0, +) - 1) <= probabilityTolerance + Double.ulpOfOne
            else {
                throw EndgameError.invalidValue("strategy")
            }
            return EndgameStrategy(cards: hand, probabilities: probabilities)
        }
        return (strategy, seen)
    }

    private static func expectedValueRows(_ fields: [String: String], actionCount: Int) throws
        -> [UInt64: [Double]]?
    {
        guard let raw = fields["ev"], !raw.isEmpty else { return nil }
        var result: [UInt64: [Double]] = [:]
        for row in raw.split(separator: ";", omittingEmptySubsequences: false) {
            let parts = row.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw EndgameError.invalidValue("ev") }
            let hand = try hand(String(parts[0]))
            let mask = hand.reduce(UInt64(0)) { $0 | $1.identityBit }
            let values = try parts[1].split(separator: "/", omittingEmptySubsequences: false).map { token -> Double in
                guard let value = Double(token), value.isFinite else { throw EndgameError.invalidValue("ev") }
                return value
            }
            guard values.count == actionCount else { throw EndgameError.invalidValue("ev") }
            result[mask] = values
        }
        return result
    }

    private static func number(_ number: Double) -> String {
        var text = String(format: "%.*f", locale: locale, decimalPlaces, number)
        while text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        return text
    }
    private static func handsText(_ values: [WeightedCombination]) throws -> String {
        guard !values.isEmpty else { throw EndgameError.invalidValue("hands") }
        var seen = Set<UInt64>()
        return try values.map { value in
            _ = try hand(value.cards.map(\.description).joined())
            guard value.weight.isFinite, value.weight >= minimumWeight, value.weight <= 1,
                seen.insert(value.mask).inserted
            else { throw EndgameError.invalidValue("hands") }
            return value.cards.map(\.description).joined() + ":" + number(value.weight)
        }.joined(separator: ",")
    }
    private static func fields(_ text: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { throw EndgameError.invalidValue("line") }  // Key and value.
            let key = String(pair[0])
            guard knownKeys.contains(key) else { continue }
            guard result[key] == nil else { throw EndgameError.invalidValue(key) }
            result[key] = String(pair[1])
        }
        return result
    }
    private static func required(_ key: String, _ fields: [String: String]) throws -> String {
        guard let value = fields[key] else { throw EndgameError.missingKey(key) }
        return value
    }
    private static func checkVersion(_ fields: [String: String]) throws {
        guard try integer("version", fields) == version else { throw EndgameError.invalidValue("version") }
    }
    private static func integer(_ key: String, _ fields: [String: String]) throws -> Int {
        let raw = try required(key, fields)
        guard !raw.isEmpty, raw.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(raw), number >= 0 else {
            throw EndgameError.invalidValue(key)
        }
        return number
    }
    private static func decimal(_ key: String, _ fields: [String: String]) throws -> Double {
        guard let number = Double(try required(key, fields)), number.isFinite, number >= 0 else {
            throw EndgameError.invalidValue(key)
        }
        return number
    }
    private static func cards(_ text: String) throws -> [Card] {
        let symbols = Array(text)
        guard symbols.count % cardCharacters == 0 else { throw EndgameError.invalidHand(text) }
        return try stride(from: 0, to: symbols.count, by: cardCharacters).map { offset in
            guard let card = Card(String(symbols[offset..<(offset + cardCharacters)])) else {
                throw EndgameError.invalidHand(text)
            }
            return card
        }
    }
    private static func hand(_ text: String) throws -> [Card] {
        let values = try cards(text)
        guard values.count == PokerRules.holeCards, Set(values).count == PokerRules.holeCards else {
            throw EndgameError.invalidHand(text)
        }
        return values
    }
    private static func hands(_ text: String) throws -> [WeightedCombination] {
        if text.isEmpty { return [] }
        var seen = Set<UInt64>()
        return try text.split(separator: ",", omittingEmptySubsequences: false).map { raw in
            let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let weight = Double(parts[1]), weight.isFinite, weight > 0, weight <= 1 else {
                throw EndgameError.invalidValue("hands")
            }
            let value = WeightedCombination(cards: try hand(String(parts[0])), weight: weight)
            guard seen.insert(value.mask).inserted else { throw EndgameError.invalidHand(String(parts[0])) }
            return value
        }
    }
}
