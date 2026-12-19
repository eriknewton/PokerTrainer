import Foundation
import PokerCore

/// One finished hand's lasting facts: kept for every hand ever played, unlike the coach's written
/// feedback, which `HistoryStore` keeps only for the newest hands. Seats count clockwise from you, so
/// seat 0 is always you and seat 1 is the player who acts next after you.
public struct LedgerHand: Codable, Sendable, Equatable, Identifiable {
    /// One betting action in the order it happened. Blind posts are not actions.
    public struct Action: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable { case fold, check, call, bet, raise }
        public let seat: Int
        public let street: HandState
        public let kind: Kind
        /// Chips this action put in.
        public let paid: Int
        public init(seat: Int, street: HandState, kind: Kind, paid: Int) {
            self.seat = seat
            self.street = street
            self.kind = kind
            self.paid = paid
        }
    }
    /// One coach grade, reduced to what pattern counts need.
    public struct Grade: Codable, Sendable, Equatable {
        public let street: String
        public let verdict: StoredVerdict
        public let rule: CoachRule?
        public let evLossBB: Double?
        public init(street: String, verdict: StoredVerdict, rule: CoachRule?, evLossBB: Double? = nil) {
            self.street = street
            self.verdict = verdict
            self.rule = rule
            self.evLossBB = evLossBB
        }
    }
    public struct Opponent: Codable, Sendable, Equatable {
        public let seat: Int
        public let name: String
        public let style: String
        public init(seat: Int, name: String, style: String) {
            self.seat = seat
            self.name = name
            self.style = style
        }
    }
    public let id: UUID
    public let date: Date
    /// The preset table, or nil for a custom lineup.
    public let table: String?
    /// Chips each player started the table with; nil for hands saved before it was recorded.
    public let startingStack: Int?
    public let position: Position
    public let cards: [Card]
    public let board: [Card]
    public let netChips: Int
    /// All chips awarded this hand.
    public let pot: Int
    public let showdown: Bool
    /// Seats that won chips.
    public let winners: [Int]
    public let opponents: [Opponent]
    /// Every betting action; nil for hands saved before actions were recorded.
    public let actions: [Action]?
    /// Coach grades; empty when the coach was off.
    public let grades: [Grade]
    /// Cards a pro chose to show you after you folded to it; nil when nobody showed.
    public let shown: Shown?
    /// The hand's big blind; nil for hands saved before it was recorded, which were all played at 2.
    public let bigBlind: Int?
    /// Tournament only: the seats dealt in, when players were already out; nil means all six.
    public let seatsIn: [Int]?
    /// A tournament hand. Its chips are tournament chips, so `PlayPatterns` leaves it out of every
    /// measure made in chips or big blinds and keeps it only for the coach's grades.
    /// Must match `GameKind.tournamentTableName` in TableSettings.swift.
    public var isTournament: Bool { table == GameKind.tournamentTableName }

    /// A pro's voluntary show: whose cards, and whether they were a bluff or a strong hand.
    public struct Shown: Codable, Sendable, Equatable {
        public let seat: Int
        public let cards: [Card]
        public let kind: ShownHand
        public init(seat: Int, cards: [Card], kind: ShownHand) {
            self.seat = seat
            self.cards = cards
            self.kind = kind
        }
    }

    public init(
        id: UUID = UUID(), date: Date = Date(), table: String?, startingStack: Int?, position: Position,
        cards: [Card], board: [Card], netChips: Int, pot: Int, showdown: Bool, winners: [Int],
        opponents: [Opponent], actions: [Action]?, grades: [Grade], shown: Shown? = nil, bigBlind: Int? = nil,
        seatsIn: [Int]? = nil
    ) {
        self.id = id
        self.date = date
        self.table = table
        self.startingStack = startingStack
        self.position = position
        self.cards = cards
        self.board = board
        self.netChips = netChips
        self.pot = pot
        self.showdown = showdown
        self.winners = winners
        self.opponents = opponents
        self.actions = actions
        self.grades = grades
        self.shown = shown
        self.bigBlind = bigBlind
        self.seatsIn = seatsIn
    }

    public var tableKind: TableKind? { table.flatMap(TableKind.init(rawValue:)) }

    /// Rebuilds the lasting facts from a detailed record saved before the ledger existed. Actions and
    /// the starting stack were never saved then, so they stay nil rather than being guessed.
    init(record: HandRecord) {
        let seats = TableSettings.defaultSeatOrder
        let opponents = zip(seats, record.opponents).map {
            Opponent(seat: $0.0, name: $0.1.name, style: $0.1.style)
        }
        let seatByName = Dictionary(
            opponents.map { ($0.name, $0.seat) } + [("You", TableSettings.humanSeat)],
            uniquingKeysWith: { first, _ in first })
        var winners: [Int] = []
        var pot = 0
        // Results read "Name wins 40 with ..." joined by "; ", and "You win ..." for you.
        for part in record.result.split(separator: ";") {
            let words = part.trimmingCharacters(in: .whitespaces).split(separator: " ")
            guard let verb = words.firstIndex(where: { $0 == "wins" || $0 == "win" }), verb + 1 < words.count,
                let amount = Int(words[verb + 1])
            else { continue }
            let name = words[..<verb].joined(separator: " ")
            if let seat = seatByName[name] { winners.append(seat) }
            pot += amount
        }
        let tableName =
            record.isTournament
            ? GameKind.tournamentTableName
            : TableKind.matching(styleLabels: Dictionary(opponents.map { ($0.seat, $0.style) }) { a, _ in a })?.rawValue
        self.init(
            id: record.id, date: record.date,
            table: tableName,
            startingStack: nil, position: record.position, cards: record.cards, board: record.board,
            netChips: record.netChips, pot: pot, showdown: !record.result.contains("after everyone else folds"),
            winners: winners, opponents: opponents, actions: nil,
            grades: record.decisions.map {
                .init(street: $0.street, verdict: $0.verdict, rule: $0.rule, evLossBB: $0.solverAdvice?.evLossBB)
            },
            bigBlind: record.bigBlind)
    }
}

/// Append-only file of every hand, one JSON line each. Appending never rewrites earlier hands, so the
/// file can grow for years without each save getting slower.
struct HandLedgerFile {
    static let fileName = "hand-ledger.jsonl"
    let url: URL
    private static let newline = Data([0x0A])

    /// Reads every readable line. A line that cannot be read (for example one cut short when the app
    /// was closed mid-save) is skipped and counted, never deleted: the file is only ever appended to.
    func load() -> (hands: [LedgerHand], unreadable: Int)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        var hands: [LedgerHand] = []
        var unreadable = 0
        for line in data.split(separator: Self.newline.first!, omittingEmptySubsequences: true) {
            if let hand = try? decoder.decode(LedgerHand.self, from: Data(line)) {
                hands.append(hand)
            } else {
                unreadable += 1
            }
        }
        return (hands, unreadable)
    }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Adds hands at the end. A file whose last line was cut short gets a line break first, so the new
    /// hand is never glued to the broken one.
    func append(_ hands: [LedgerHand]) throws {
        guard !hands.isEmpty else { return }
        let encoder = JSONEncoder()
        var data = Data()
        for hand in hands {
            data.append(try encoder.encode(hand))
            data.append(Self.newline)
        }
        if !exists {
            try data.write(to: url, options: .atomic)
            return
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Self.newline { data.insert(Self.newline.first!, at: 0) }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: data)
    }

    func remove() throws {
        if exists { try FileManager.default.removeItem(at: url) }
    }
}
