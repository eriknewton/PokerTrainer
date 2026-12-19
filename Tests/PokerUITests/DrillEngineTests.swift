import Foundation
import PokerCore
@testable import PokerUI
import Testing

private enum DrillTestConfig {
    static let priceQuestions = 500
    static let chanceQuestions = 200
    static let callQuestions = 200
    static let sequenceLength = 6
    static let seed: UInt64 = 7
    static let callShare = 0.30...0.70
    static let forbidden = #"\b(equity|pot odds|outs|solver|optimal|GTO|range)\b|You's|  "#
}

private func scan(_ strings: [String]) {
    for string in strings {
        #expect(
            string.range(of: DrillTestConfig.forbidden, options: [.regularExpression, .caseInsensitive]) == nil,
            "Unexpected wording: \(string)")
    }
}

private func checkDeal(_ deal: DrillDeal) {
    #expect(deal.hero.count == PokerRules.holeCards)
    #expect(deal.opponent.count == PokerRules.holeCards)
    #expect([PokerRules.flopBoardCards, PokerRules.turnBoardCards].contains(deal.board.count))
    let all = deal.hero + deal.opponent + deal.board
    // Two private cards per player plus a flop/turn is seven/eight cards, not six/seven.
    #expect(Set(all).count == all.count)
    #expect(all.count == PokerRules.holeCards * TableRules.minimumSeats + deal.board.count)
}

@Test func priceDrillFiveHundredQuestions() async throws {
    let engine = DrillEngine(random: SeededGenerator(seed: DrillTestConfig.seed))
    for _ in 0..<DrillTestConfig.priceQuestions {
        let question = try await engine.question(.price)
        guard case .price(let q) = question else {
            Issue.record("Wrong question kind")
            return
        }
        let expected = Int((try PotOdds.price(call: q.bet, pot: q.pot + q.bet) * DrillRules.percentScale).rounded())
        #expect(q.correctPercent == expected)
        #expect(q.answers.count == DrillRules.answerCount)
        #expect(Set(q.answers).count == DrillRules.answerCount)
        #expect(q.answers.filter { $0 == expected }.count == 1)
        #expect(q.answers.indices.filter { question.accepts($0) }.count == 1)
        #expect(!question.accepts(-1))
        #expect(!question.accepts(q.answers.count))
        #expect(q.bet + q.pot + q.bet == q.total)
        #expect(DrillRules.potRange.contains(q.pot))
        #expect(DrillRules.betFractions.contains { Int((Double(q.pot) * $0).rounded()) == q.bet })
        #expect(
            q.explanation
                == "You pay \(q.bet) to win \(q.total) in total (the \(q.pot) pot, the \(q.bet) bet, and your own \(q.bet)). \(q.bet) out of \(q.total) is \(expected)%."
        )
        scan([q.context, q.prompt, q.explanation, DrillRules.priceRule] + q.answers.map { "\($0)%" })
    }
}

@Test func chanceDrillTwoHundredQuestions() async throws {
    let engine = DrillEngine(random: SeededGenerator(seed: DrillTestConfig.seed))
    var boardCounts = Set<Int>()
    for _ in 0..<DrillTestConfig.chanceQuestions {
        let question = try await engine.question(.chance)
        guard case .chance(let q) = question else {
            Issue.record("Wrong question kind")
            return
        }
        checkDeal(q.deal)
        boardCounts.insert(q.deal.board.count)
        #expect((0...1).contains(q.chance))
        // Independently check the primary band's interval, rather than calling the band helper.
        switch q.correctBand {
        case .under30: #expect(q.chance < 0.30)
        case .from30To50: #expect((0.30...0.50).contains(q.chance))
        case .from50To70: #expect(q.chance > 0.50 && q.chance <= 0.70)
        case .over70: #expect(q.chance > 0.70)
        }
        #expect(question.accepts(q.correctBand.rawValue))
        let draw = try DrawOuts.count(hero: q.deal.hero, board: q.deal.board)
        #expect(q.draw.count == draw.flush.union(draw.openEndedStraight).union(draw.gutshotStraight).count)
        #expect(q.explanation.contains(q.assumption))
        scan([q.prompt, q.assumption, q.explanation, q.draw.explanation] + ChanceBand.allCases.map(\.title))
    }
    #expect(boardCounts == [PokerRules.flopBoardCards, PokerRules.turnBoardCards])
}

@Test func chanceBandEdgesAcceptBothNeighbors() {
    let cases: [(Double, Set<ChanceBand>)] = [
        (0, [.under30]), (1, [.over70]),
        (0.279, [.under30]), (0.28, [.under30, .from30To50]),
        (0.30, [.under30, .from30To50]), (0.32, [.under30, .from30To50]),
        (0.321, [.from30To50]), (0.479, [.from30To50]),
        (0.48, [.from30To50, .from50To70]), (0.50, [.from30To50, .from50To70]),
        (0.52, [.from30To50, .from50To70]), (0.521, [.from50To70]),
        (0.679, [.from50To70]), (0.68, [.from50To70, .over70]),
        (0.70, [.from50To70, .over70]), (0.72, [.from50To70, .over70]), (0.721, [.over70]),
    ]
    for (chance, expected) in cases { #expect(ChanceBand.accepted(for: chance) == expected) }
}

@Test func drillDrawCountsAndPlainWording() throws {
    let cases: [(String, String, Int)] = [
        ("Ah 7h", "Kh 9h 4c", 9),
        ("8h 7d", "6c 5s Kc", 8),
        ("8h 7h", "6h 5h Kc", 15),
    ]
    for (hero, board, expected) in cases {
        let draw = try DrillDraw(hero: PreviewData.cards(hero), board: PreviewData.cards(board))
        #expect(draw.count == expected)
        #expect(
            draw.explanation.contains(
                "Multiply by 4 (about \(expected * 4)%) only when you are sure to see both cards, such as when someone is all-in."
            ))
        #expect(draw.explanation.contains("With one card to come, multiply by 2: about \(expected * 2)%."))
        scan([draw.explanation])
    }
    let turn = try DrillDraw(hero: PreviewData.cards("Ah 7h"), board: PreviewData.cards("Kh 9h 4c 2s"))
    #expect(turn.count == 9)
    #expect(turn.explanation.contains("multiply by 2: about 18%"))
    let made = try DrillDraw(hero: PreviewData.cards("Ah 7h"), board: PreviewData.cards("Kh 9h 4h"))
    #expect(made.count == 0)
    #expect(made.explanation.isEmpty)
}

@Test func callDrillTwoHundredQuestionsAndMix() async throws {
    let engine = DrillEngine(random: SeededGenerator(seed: DrillTestConfig.seed))
    var calls = 0
    var opponents = Set<String>()
    for _ in 0..<DrillTestConfig.callQuestions {
        let question = try await engine.question(.call)
        guard case .call(let q) = question else {
            Issue.record("Wrong question kind")
            return
        }
        checkDeal(q.deal)
        opponents.insert(q.opponent.name)
        let expected = try PotOdds.compare(equity: q.chance, call: q.bet, pot: q.pot + q.bet)
        #expect(q.comparison == expected)
        #expect(q.advice.price == expected.requiredEquity)
        #expect(q.advice.equity == q.chance)
        if expected.verdict == .profitable { calls += 1 }
        for decision in DrillDecision.allCases {
            let accepted =
                expected.verdict == .close || (decision == .call && expected.verdict == .profitable)
                || (decision == .fold && expected.verdict == .unprofitable)
            #expect(question.accepts(decision.rawValue) == accepted)
        }
        #expect(
            q.assumption
                == (q.usedFallback
                    ? "Against the stronger hands \(q.opponent.name) usually plays."
                    : "Against the hands \(q.opponent.name) would bet this way."))
        #expect(q.position == DrillRules.seatPositions[q.opponent.id])
        scan(
            [
                q.context, q.assumption, q.explanation, q.opponent.styleLabel, q.position.rawValue,
                q.advice.assumption, q.advice.verdict, q.futureBetWarning ?? "",
            ] + DrillDecision.allCases.map(\.title))
    }
    let share = Double(calls) / Double(DrillTestConfig.callQuestions)
    print("DRILL call share: \(share)")
    #expect(DrillTestConfig.callShare.contains(share), "Call share: \(share)")
    #expect(opponents == Set(TableSettings().opponents.map(\.name)))
}

@Test func closeCallSpotsAcceptBothAnswers() throws {
    let call = 30
    let potIncludingBet = 90
    let price = try PotOdds.price(call: call, pot: potIncludingBet)
    for delta in [-0.019, 0, 0.019] {
        let comparison = try PotOdds.compare(equity: price + delta, call: call, pot: potIncludingBet)
        #expect(comparison.verdict == .close)
        #expect(DrillDecision.call.isAccepted(by: comparison.verdict))
        #expect(DrillDecision.fold.isAccepted(by: comparison.verdict))
    }
    for delta in [-0.021, 0.021] {
        let comparison = try PotOdds.compare(equity: price + delta, call: call, pot: potIncludingBet)
        #expect(DrillDecision.allCases.filter { $0.isAccepted(by: comparison.verdict) }.count == 1)
    }
}

@Test func drillSeedsReproduceMixedSequence() async throws {
    let first = DrillEngine(random: SeededGenerator(seed: DrillTestConfig.seed))
    let second = DrillEngine(random: SeededGenerator(seed: DrillTestConfig.seed))
    for _ in 0..<DrillTestConfig.sequenceLength {
        for kind in DrillKind.allCases {
            let a = try await first.question(kind)
            let b = try await second.question(kind)
            #expect(a == b)
        }
    }
    scan(DrillKind.allCases.flatMap { [$0.title, $0.subtitle] })
}

@MainActor @Test func drillProgressPersistsScheduleAndResets() throws {
    let suite = "PokerTrainer.drill-tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
    let progress = DrillProgress(defaults: defaults)
    for kind in DrillKind.allCases {
        #expect(progress[kind] == DrillCount())
        progress.record(kind, correct: true, now: fixedNow)
        progress.record(kind, correct: false, now: fixedNow)
    }
    let reloaded = DrillProgress(defaults: defaults)
    for kind in DrillKind.allCases {
        #expect(reloaded[kind].answered == 2 && reloaded[kind].correct == 1 && reloaded[kind].streak == 0)
        #expect(!reloaded[kind].isDue(now: fixedNow))
        #expect(reloaded[kind].isDue(now: fixedNow.addingTimeInterval(4_000)))
    }
    let persisted = try #require(defaults.persistentDomain(forName: suite))
    #expect(persisted.count == DrillKind.allCases.count * 4)
    #expect(persisted.values.allSatisfy { $0 is Int })
    reloaded.reset()
    let reset = DrillProgress(defaults: defaults)
    for kind in DrillKind.allCases { #expect(reset[kind] == DrillCount()) }
}

@Test func extendedDrillsAreDeterministicAndPlainEnglish() async throws {
    let engine = DrillEngine(
        random: SeededGenerator(seed: DrillTestConfig.seed),
        mistakeHands: HistoryFixtures.records)
    for kind in [DrillKind.preflop, .shortStack, .postflop, .river, .mistakes] {
        for _ in 0..<20 {
            let question = try await engine.question(kind)
            switch question {
            case .preflop(let q):
                #expect(!q.acceptedIndices.isEmpty)
                scan([q.context, q.prompt, q.explanation] + q.choices)
            case .shortStack(let q):
                #expect(!q.acceptedIndices.isEmpty && (5...12).contains(q.bigBlinds))
                scan([q.context, q.prompt, q.explanation] + q.choices)
            case .postflop(let q):
                #expect(!q.acceptedIndices.isEmpty)
                scan([q.context, q.prompt, q.explanation] + q.choices)
            case .river(let q):
                #expect(!q.acceptedIndices.isEmpty && q.deal.board.count == PokerRules.riverBoardCards)
                scan([q.context, q.prompt, q.explanation] + q.choices)
            case .mistake(let q):
                #expect(!q.acceptedIndices.isEmpty)
                scan([q.context, q.prompt, q.explanation] + q.choices)
            default:
                Issue.record("Unexpected question type for \(kind)")
            }
        }
    }
}

@MainActor @Test func drillVisitCountsOnceAndWaitsForNext() async throws {
    let suite = "PokerTrainer.drill-visit.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let progress = DrillProgress(defaults: defaults)
    let visit = DrillVisit(kind: .price, progress: progress, seed: DrillTestConfig.seed)
    #expect(visit.question == nil)
    visit.choose(0)
    #expect(visit.count.answered == 0)
    await visit.load()
    let first = try #require(visit.question)
    guard case .price(let q) = first else {
        Issue.record("Wrong question kind")
        return
    }
    let correct = try #require(q.answers.firstIndex(of: q.correctPercent))
    visit.next()
    #expect(visit.question == first)
    visit.choose(correct)
    visit.choose(correct)
    #expect(visit.count.answered == 1 && visit.count.correct == 1 && visit.count.streak == 1)
    #expect(progress[.price] == visit.count)
    await visit.load()
    #expect(visit.question == first)
    visit.next()
    #expect(visit.question == nil && visit.answer == nil)
    await visit.load()
    #expect(visit.question != first)
    let freshVisit = DrillVisit(kind: .price, progress: progress, seed: DrillTestConfig.seed)
    #expect(freshVisit.count == DrillCount())
    #expect(progress[.price].answered == 1)
}
