import Foundation
import PokerCore
@testable import PokerUI
import Testing

#if canImport(AppKit)
    import AppKit
#endif

private enum LowStakesTest {
    static let hands = 3_000
    static let sessionHands = 40
    static let stepLimit = 1_000
    static let handsPerRaise = 60
    static let minimumCallerRaises = 30
    static let dealSeed: UInt64 = 0x1100D
    static let actionSeed: UInt64 = 0x11AC7
    static let quietSeats = [1, 2, 3, 5]
    static let callerSeats = [2, 3, 5]
}

@Test func tableKindsMatchExactSeatsPreserveNamesAndRoundTrip() throws {
    let expected: [TableKind: [(Int, PlayerPersonality, PlayerSkill)]] = [
        .mixed: [
            (3, .callsALot, .beginner), (1, .cautious, .regular), (2, .aggressive, .regular),
            (4, .wild, .beginner), (5, .solid, .strong),
        ],
        .lowStakes: [
            (3, .callsALot, .beginner), (1, .cautious, .regular), (2, .callsALot, .regular),
            (4, .wild, .beginner), (5, .callsALot, .beginner),
        ],
        .strongest: (1..<TableRules.trainerSeats).map { ($0, .solid, .strong) },
        .pros: [
            (1, .bully, .strong), (2, .reader, .strong), (3, .relentless, .strong), (4, .trapper, .strong),
            (5, .needler, .strong),
        ],
    ]
    for kind in TableKind.allCases {
        var settings = TableSettings()
        for index in settings.opponents.indices {
            settings.opponents[index].name = "Saved \(settings.opponents[index].id)"
        }
        settings.opponents.reverse()  // Presets address IDs, never array offsets.
        let names = settings.opponents.map(\.name)
        settings.setTable(kind)
        #expect(settings.tableKind == kind)
        for (id, personality, skill) in expected[kind]! {
            let opponent = try #require(settings.opponents.first { $0.id == id })
            #expect(opponent.personality == personality && opponent.skill == skill)
        }
        #expect(settings.opponents.map(\.name) == names)
        let data = try JSONEncoder().encode(settings)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["tableKind"] == nil)  // No migration or additional persisted state.
        let decoded = try JSONDecoder().decode(TableSettings.self, from: data)
        #expect(decoded == settings && decoded.tableKind == kind)
        let original = settings.opponents[0]
        settings.opponents[0].personality = .aggressive
        #expect(settings.tableKind == nil)
        settings.opponents[0] = original
        #expect(settings.tableKind == kind)
        settings.opponents[0].skill = original.skill == .strong ? .beginner : .strong
        #expect(settings.tableKind == nil)
        settings.opponents[0] = original
        #expect(settings.tableKind == kind)
        settings.setStrongestTable(true)
        #expect(settings.strongestTable && settings.tableKind == .strongest)
        settings.setStrongestTable(false)
        #expect(!settings.strongestTable && settings.tableKind == .mixed)
        #expect(settings.opponents.map(\.name) == names)
    }
}

@Test func lowStakesQuietRaiseFrequencyMeasurement() throws {
    var settings = TableSettings()
    settings.setTable(.lowStakes)
    let policies = (0..<TableRules.trainerSeats).map { seat in
        let opponent = settings.opponents.first { $0.id == seat }
        return RuleBasedPolicy(personality: opponent?.personality ?? .solid, skill: opponent?.skill ?? .regular)
    }
    var deals = SeededGenerator(seed: LowStakesTest.dealSeed)
    var actions = SeededGenerator(seed: LowStakesTest.actionSeed)
    var preflopHands = Array(repeating: 0, count: policies.count)
    var postflopRaises = preflopHands
    for hand in 0..<LowStakesTest.hands {
        // Fresh 100-big-blind stacks per deal isolate frequency from bust-outs; every seat is dealt in.
        var engine = try TableEngine(
            players: policies.indices.map {
                TablePlayer(id: "\($0)", displayName: "Seat \($0)", stack: settings.startingStack)
            },
            configuration: .init(
                smallBlind: TableSettings.smallBlind, bigBlind: TableSettings.bigBlind,
                startingStack: settings.startingStack), initialButton: hand % policies.count)
        try engine.startHand(using: &deals)
        var raisedBeforeFlop = Set<Int>()
        var steps = 0
        while engine.state != .complete {
            steps += 1
            try #require(steps < LowStakesTest.stepLimit)
            if let seat = engine.actingSeat {
                let context = try engine.policyContext()
                let action = policies[seat].action(in: context, using: &actions)
                try #require(context.legalActions.contains(action))
                if case .raise = action {
                    if context.state == .preflop {
                        raisedBeforeFlop.insert(seat)
                    } else if (context.legalActions.callAmount ?? 0) > 0 {
                        postflopRaises[seat] += 1
                    }
                }
                try engine.apply(action, by: seat)
            } else {
                try engine.advance()
            }
        }
        #expect(engine.snapshot().seats.reduce(0) { $0 + $1.stack } == settings.startingStack * policies.count)
        for seat in raisedBeforeFlop { preflopHands[seat] += 1 }
    }
    for seat in LowStakesTest.quietSeats {
        print(
            "LOW STAKES seat \(seat), \(policies[seat].personality) \(policies[seat].skill): dealt \(LowStakesTest.hands), preflop raising hands \(preflopHands[seat]), postflop raises \(postflopRaises[seat])"
        )
        #expect(preflopHands[seat] * LowStakesTest.handsPerRaise >= LowStakesTest.hands)
    }
    let callerRaises = LowStakesTest.callerSeats.reduce(0) { $0 + postflopRaises[$1] }
    print("LOW STAKES callers combined postflop raises: \(callerRaises)")
    #expect(callerRaises >= LowStakesTest.minimumCallerRaises)
}

@MainActor @Test func fortyLowStakesSessionHandsConserveChipsAndRecordOnce() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let history = HistoryStore(directory: directory)
    var settings = TableSettings()
    settings.setTable(.lowStakes)
    settings.timer = .off
    settings.coach = .off
    let session = try GameSession(
        settings: settings, seed: LowStakesTest.dealSeed,
        actionPause: 0, boardPause: 0, historyStore: history)
    defer { session.stop() }
    var total = settings.startingStack * TableRules.trainerSeats
    for hand in 1...LowStakesTest.sessionHands {
        if session.needsTopUp {
            session.topUp()
            total += settings.startingStack
        }
        total +=
            session.seats.filter { $0.id != TableSettings.humanSeat && $0.stack == 0 }.count * settings.startingStack
        await session.startHand()
        var steps = 0
        while !session.isComplete {
            steps += 1
            try #require(steps < LowStakesTest.stepLimit)
            #expect(session.seats.reduce(session.pot) { $0 + $1.stack } == total)
            try #require(session.errorMessage == nil)
            let legal = try #require(session.humanLegalActions)
            await session.act(legal.canCheck ? .check : .call)
        }
        #expect(session.seats.reduce(0) { $0 + $1.stack } == total)
        #expect(history.records.count == hand)
        #expect(history.records.filter { $0.handNumber == hand }.count == 1)
        await session.continueAfterReview()
        #expect(history.records.count == hand)
    }
}

@Test func tableChoiceAndOpponentCopyUsesPlainEnglish() {
    let strings =
        TableKind.allCases.map(\.rawValue)
        + PlayerPersonality.allCases.flatMap {
            let opponent = OpponentSettings(id: 1, name: "Otis", personality: $0, skill: .strong)
            return [opponent.subtitle, opponent.styleLabel]
        }
    for text in strings {
        #expect(
            text.range(
                of: #"\b(solver|optimal|GTO|equity|pot odds|outs|range|EV|dominated)\b"#,
                options: [.regularExpression, .caseInsensitive]) == nil)
    }
}

#if canImport(AppKit)
    @MainActor @Test func setupSubtitlesFitOneLineAtPhoneWidth() {
        let phoneWidth = 390.0
        // Subtitle uses the full text column below the name and skill: no trailing skill/chevron deduction.
        let available =
            phoneWidth - Theme.Space.page * 2 - Theme.Space.panel * 2 - Theme.Size.avatar - Theme.Space.regular
        for opponent in TableSettings().opponents {
            let width = (opponent.subtitle as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: Theme.TypeScale.caption)
            ]).width
            print("SETUP subtitle \(opponent.styleLabel): \(width) / \(available) points")
            #expect(width <= available)
        }
    }
#endif

@Test func shufflingTheProsKeepsNamesAndStaysAProsTable() throws {
    var settings = TableSettings()
    settings.setTable(.pros)
    let names = Dictionary(uniqueKeysWithValues: settings.opponents.map { ($0.id, $0.name) })
    var random = SeededGenerator(seed: 0x5A0F)
    var sawPair = false
    var lineups = Set<[PlayerPersonality]>()
    for _ in 0..<60 {
        let before = settings.opponents.map(\.personality)
        settings.shufflePros(using: &random)
        let after = settings.opponents.map(\.personality)
        #expect(after != before)
        #expect(settings.tableKind == .pros)
        #expect(Dictionary(uniqueKeysWithValues: settings.opponents.map { ($0.id, $0.name) }) == names)
        let counts = Dictionary(grouping: after, by: { $0 }).mapValues(\.count)
        #expect(counts.values.max()! <= 2)
        if counts.count < PlayerPersonality.pros.count { sawPair = true }
        lineups.insert(after)
        let labels = Dictionary(uniqueKeysWithValues: settings.opponents.map { ($0.id, $0.styleLabel) })
        #expect(TableKind.matching(styleLabels: labels) == .pros)
    }
    #expect(sawPair && lineups.count > 20)
    settings.shufflePros = false
    let decoded = try JSONDecoder().decode(TableSettings.self, from: JSONEncoder().encode(settings))
    #expect(decoded == settings && !decoded.shufflePros)
}

@Test func ringsMarkWhoBetsFirstBeforeAndAfterTheFlop() {
    func seat(_ id: Int, _ position: Position, folded: Bool = false, allIn: Bool = false) -> SessionSeat {
        SessionSeat(
            id: id, name: "\(id)", stack: 100, position: position, personalityLabel: "", folded: folded,
            isAllIn: allIn, currentBet: 0, lastAction: "", cards: [])
    }
    let seats = [
        seat(0, .underTheGun, folded: true), seat(1, .hijack), seat(2, .cutoff), seat(3, .button),
        seat(4, .smallBlind, allIn: true), seat(5, .bigBlind),
    ]
    // Before the flop the seat left of the big blind opens, even once folded; after it, the first player
    // left of the button who can still bet (the small blind is all-in, so the big blind).
    #expect(
        TableDisplay.firstToAct(seats: seats, beforeFlopRound: false)
            == .init(beforeFlop: 0, afterFlop: 5, beforeFlopRound: false))
}
