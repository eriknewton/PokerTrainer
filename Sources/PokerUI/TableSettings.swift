import Foundation
import Observation
import PokerCore

/// Persisted decision deadline; off has no countdown task.
public enum DecisionTimer: Int, CaseIterable, Codable, Sendable {
    case off = 0
    case thirty = 30
    case fifteen = 15
    case eight = 8
    public var label: String { self == .off ? "Off" : "\(rawValue) s" }
}

/// Controls when the optional coaching explanation is presented.
public enum CoachLevel: String, CaseIterable, Codable, Sendable {
    case off = "Off"
    case afterHand = "After each hand"
    case everyDecision = "Every decision"

    /// What Setup shows. `.off` keeps its saved raw value "Off" for old settings, but the coach is never
    /// fully off any more: it watches and grades every hand, and shows itself only when asked.
    public var label: String { self == .off ? "On request" : rawValue }
}

/// Controls how much standard poker vocabulary Coach Chat and explanations use.
public enum CoachDepth: String, CaseIterable, Codable, Sendable {
    case plainEnglish = "Plain English"
    case clubRegular = "Club regular"
    case advanced = "Advanced"
    public var subtitle: String {
        switch self {
        case .plainEnglish: "Everyday words only; no poker jargon."
        case .clubRegular: "Adds equity, pot odds, range, SPR, and c-bets."
        case .advanced: "Adds EV in big blinds, solver frequencies, and blockers."
        }
    }
}

/// Editable opponent identity, with engine personality and skill preserved losslessly.
public struct OpponentSettings: Identifiable, Equatable, Codable, Sendable {
    public var id: Int
    public var name: String
    public var personality: PlayerPersonality
    public var skill: PlayerSkill
    public var styleLabel: String { personality == .solid ? "Strong" : personality.rawValue }
    public var subtitle: String {
        switch personality {
        case .callsALot: "Rarely folds; raises only with a strong hand"
        case .cautious: "Bets only with strong hands"
        case .aggressive: "Bets and bluffs often"
        case .wild: "Plays too many hands, too hard"
        case .solid: "Chooses hands and weighs the call price"
        case .bully: "Raises and reraises all the time"
        case .relentless: "Keeps betting; big bets on scary cards"
        case .trapper: "Slow-plays and check-raises"
        case .reader: "Studies your habits and attacks them"
        case .needler: "Small bets whenever you check"
        }
    }
    public init(id: Int, name: String, personality: PlayerPersonality, skill: PlayerSkill) {
        self.id = id
        self.name = name
        self.personality = personality
        self.skill = skill
    }
    private enum CodingKeys: CodingKey { case id, name, personality, skill }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        let style = try values.decode(String.self, forKey: .personality)
        let level = try values.decode(String.self, forKey: .skill)
        guard let personality = PlayerPersonality(rawValue: style), let skill = PlayerSkill(rawValue: level) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Unknown opponent style or skill"))
        }
        self.personality = personality
        self.skill = skill
    }
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(personality.rawValue, forKey: .personality)
        try values.encode(skill.rawValue, forKey: .skill)
    }
}

/// Starting depth in big blinds; chips always follow the table's blind size.
public enum BuyIn: Int, CaseIterable, Codable, Sendable {
    case short = 40
    case standard = 100
    case deep = 200
    public var name: String {
        switch self {
        case .short: "Short"
        case .standard: "Standard"
        case .deep: "Deep"
        }
    }
    public var label: String { "\(rawValue) big blinds" }
}

/// Which game the table plays. Saved settings from before tournaments decode as a cash game.
public enum GameKind: String, CaseIterable, Codable, Sendable {
    /// Fixed blinds; busted opponents refill and you can top up.
    case cash = "Cash game"
    /// A single-table tournament (`TournamentRules`): rising blinds, no top-ups, last player standing.
    case tournament = "Tournament"
    /// The table name saved with each tournament hand in the history and ledger.
    /// Must match `LedgerHand.isTournament` and `HandRecord.isTournament` in HandLedger.swift and HandRecord.swift.
    static let tournamentTableName = "Tournament"
}

/// A ready-to-play opponent lineup; a custom lineup has no selected kind.
public enum TableKind: String, CaseIterable, Sendable {
    case mixed = "Mixed"
    case lowStakes = "Low stakes"
    case strongest = "Strongest"
    case pros = "Pros"

    fileprivate var lineup: [Int: TableLineups.Style] {
        switch self {
        case .mixed: TableLineups.mixed
        case .lowStakes: TableLineups.lowStakes
        case .strongest: TableLineups.strongest
        case .pros: TableLineups.pros
        }
    }
}

// Seat IDs, styles and skills have one source of truth; names are never part of a preset.
private enum TableLineups {
    struct Style: Sendable {
        let personality: PlayerPersonality
        let skill: PlayerSkill
    }
    static let mixed: [Int: Style] = [
        3: .init(personality: .callsALot, skill: .beginner),
        1: .init(personality: .cautious, skill: .regular),
        2: .init(personality: .aggressive, skill: .regular),
        4: .init(personality: .wild, skill: .beginner),
        5: .init(personality: .solid, skill: .strong),
    ]
    static let lowStakes: [Int: Style] = [
        3: .init(personality: .callsALot, skill: .beginner),
        1: .init(personality: .cautious, skill: .regular),
        2: .init(personality: .callsALot, skill: .regular),
        4: .init(personality: .wild, skill: .beginner),
        5: .init(personality: .callsALot, skill: .beginner),
    ]
    static let strongest = Dictionary(
        uniqueKeysWithValues: mixed.keys.map {
            ($0, Style(personality: .solid, skill: .strong))
        })
    /// Five kinds of pro (research note, section 8). The Bully sits right after you so it acts after
    /// you before the flop and attacks every open; the Reader sits two seats on, where Ines has beaten you.
    static let pros: [Int: Style] = [
        1: .init(personality: .bully, skill: .strong),
        2: .init(personality: .reader, skill: .strong),
        3: .init(personality: .relentless, skill: .strong),
        4: .init(personality: .trapper, skill: .strong),
        5: .init(personality: .needler, skill: .strong),
    ]
    static let namedSeats = [(3, "Marla"), (1, "Otis"), (2, "Ines"), (4, "Bram"), (5, "Suki")]
}

/// Local table preferences. Opponent IDs are their clockwise seat indices.
public struct TableSettings: Equatable, Codable, Sendable {
    /// Must stay 0: `LedgerHand` and `PlayPatterns` count seats clockwise from you using engine seat numbers.
    public static let humanSeat = 0
    /// The cash game's fixed blinds. A tournament's blinds rise by `TournamentRules.levels` instead;
    /// at the table use `GameSession.bigBlind`, which is right for both games.
    public static let smallBlind = 1
    public static let bigBlind = 2
    /// Chips everyone starts with: the buy-in at a cash game, the tournament's fixed starting stack.
    public var startingStack: Int {
        game == .tournament ? TournamentRules.startingChips : buyIn.rawValue * Self.bigBlind
    }
    public var game: GameKind = .cash
    public var opponents: [OpponentSettings] = TableLineups.namedSeats.map { id, name in
        let style = TableLineups.mixed[id]!
        return .init(id: id, name: name, personality: style.personality, skill: style.skill)
    }
    public var buyIn: BuyIn = .standard
    public var sounds = true
    public var timer: DecisionTimer = .fifteen
    public var coach: CoachLevel = .afterHand
    public var coachDepth: CoachDepth = .plainEnglish
    public var coachModel: String = CoachChat.defaultModel
    /// Show stacks, pot, and bet sizes in big blinds instead of raw chips.
    public var showStacksInBigBlinds = false
    /// Shorter pauses between opponent actions and street deals.
    public var fastPace = false
    /// The Pros table changes seats, and sometimes who is playing, after each game.
    public var shufflePros = true
    /// Two colored rings round the table showing who bets first before the flop and after it.
    public var showOrder = true
    public init() {}
    private enum CodingKeys: CodingKey {
        case opponents, timer, coach, coachDepth, coachModel, showStacksInBigBlinds, fastPace, buyIn, sounds,
            shufflePros, showOrder, game
    }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        opponents = try values.decode([OpponentSettings].self, forKey: .opponents)
        timer = try values.decode(DecisionTimer.self, forKey: .timer)
        coach = try values.decode(CoachLevel.self, forKey: .coach)
        coachDepth = try values.decodeIfPresent(CoachDepth.self, forKey: .coachDepth) ?? .plainEnglish
        coachModel = try values.decodeIfPresent(String.self, forKey: .coachModel) ?? CoachChat.defaultModel
        showStacksInBigBlinds = try values.decodeIfPresent(Bool.self, forKey: .showStacksInBigBlinds) ?? false
        fastPace = try values.decodeIfPresent(Bool.self, forKey: .fastPace) ?? false
        buyIn = try values.decodeIfPresent(BuyIn.self, forKey: .buyIn) ?? .standard
        sounds = try values.decodeIfPresent(Bool.self, forKey: .sounds) ?? true
        shufflePros = try values.decodeIfPresent(Bool.self, forKey: .shufflePros) ?? true
        showOrder = try values.decodeIfPresent(Bool.self, forKey: .showOrder) ?? true
        game = try values.decodeIfPresent(GameKind.self, forKey: .game) ?? .cash
    }
    /// Matches styles and skills by seat, independently of names and array order. Any strong pros in any
    /// seats is the Pros table, because that table is shuffled.
    public var tableKind: TableKind? {
        TableKind.allCases.first { kind in
            opponents.count == kind.lineup.count && Set(opponents.map(\.id)) == Set(kind.lineup.keys)
                && opponents.allSatisfy { opponent in
                    if kind == .pros { return opponent.personality.isPro && opponent.skill == .strong }
                    let style = kind.lineup[opponent.id]!
                    return opponent.personality == style.personality && opponent.skill == style.skill
                }
        }
    }
    /// Applies a lineup by seat ID, preserving every opponent's name.
    public mutating func setTable(_ kind: TableKind) {
        for index in opponents.indices {
            guard let style = kind.lineup[opponents[index].id] else { continue }
            opponents[index].personality = style.personality
            opponents[index].skill = style.skill
        }
    }
    /// Deals the pros new seats; now and then one sits out and another of a kind sits in, so you meet
    /// the same pro twice. Names stay with their seats, so a name never tells you who you are facing.
    public mutating func shufflePros<Generator: RandomNumberGenerator>(using generator: inout Generator) {
        let before = opponents.map(\.personality)
        let seats = opponents.indices.sorted { opponents[$0].id < opponents[$1].id }
        for _ in 0..<ProsShuffle.attempts {
            var styles = PlayerPersonality.pros.shuffled(using: &generator)
            if Double.random(in: 0..<1, using: &generator) < ProsShuffle.pairShare {
                styles[styles.count - 1] = styles[Int.random(in: 0..<(styles.count - 1), using: &generator)]
            }
            for (index, style) in zip(seats, styles) {
                opponents[index].personality = style
                opponents[index].skill = .strong
            }
            if opponents.map(\.personality) != before { return }
        }
    }
    public var strongestTable: Bool { tableKind == .strongest }
    public mutating func setStrongestTable(_ enabled: Bool) { setTable(enabled ? .strongest : .mixed) }
    var isValid: Bool {
        Set(opponents.map(\.id)) == Set(1..<TableRules.trainerSeats) && opponents.count == TableRules.trainerSeats - 1
            && opponents.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// How the Pros table is reshuffled.
enum ProsShuffle {
    /// Share of shuffles where one pro sits out and another style takes two seats.
    static let pairShare = 0.3
    /// Draws before giving up on a lineup different from the last one (a repeat is about 1 in 120).
    static let attempts = 8
}

/// Observable UserDefaults-backed preferences; corrupt or outdated data falls back safely.
@MainActor @Observable public final class SettingsStore {
    private static let key = "PokerTrainer.tableSettings.v1"
    @ObservationIgnored private let defaults: UserDefaults
    public var settings: TableSettings { didSet { save() } }
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
            let decoded = try? JSONDecoder().decode(TableSettings.self, from: data), decoded.isValid
        {
            settings = decoded
        } else {
            settings = TableSettings()
        }
    }
    private func save() {
        guard settings.isValid, let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

extension TableKind {
    /// Recognizes a preset table from each seat's style label, for hands saved before the table itself
    /// was recorded. A table whose styles match no preset is a custom table and returns nil.
    static func matching(styleLabels: [Int: String]) -> TableKind? {
        allCases.first { kind in
            if kind == .pros {
                let labels = Set(PlayerPersonality.pros.map(\.rawValue))
                return styleLabels.count == kind.lineup.count && styleLabels.values.allSatisfy(labels.contains)
            }
            return styleLabels.count == kind.lineup.count
                && kind.lineup.allSatisfy { seat, style in
                    styleLabels[seat]
                        == OpponentSettings(id: seat, name: "", personality: style.personality, skill: style.skill)
                        .styleLabel
                }
        }
    }
}

extension TableSettings {
    /// Seat IDs in the order `opponents` lists them by default; hand records saved opponents in this order.
    static let defaultSeatOrder = TableLineups.namedSeats.map(\.0)
}
