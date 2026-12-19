import Foundation
@testable import PokerCore
import Testing

@Test(.enabled(if: ProcessInfo.processInfo.environment["POKERCORE_BENCHMARK"] == "1"))
func evaluatorThroughput() throws {
    // Benchmark workload sizes, not poker rules. Random generation is outside the timed region.
    let sampleCount = 10_000
    let repetitions = 1_000
    let nanosecondsPerSecond = 1_000_000_000.0
    let attosecondsPerSecond = nanosecondsPerSecond * nanosecondsPerSecond
    var generator = SeededGenerator(seed: 0xBEEF)
    let hands = (0..<sampleCount).map { _ in
        var deck = Deck()
        deck.shuffle(using: &generator)
        return Array(deck.cards.prefix(PokerRules.maximumEvaluatedCards))
    }
    var checksum: UInt64 = 0
    // One untimed warm-up through every sample.
    for hand in hands { checksum &+= UInt64(try HandEvaluator.evaluate(hand).packed) }
    let clock = ContinuousClock()
    let start = clock.now
    for _ in 0..<repetitions {
        for hand in hands { checksum &+= UInt64(try HandEvaluator.evaluate(hand).packed) }
    }
    let elapsed = start.duration(to: clock.now).components
    let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / attosecondsPerSecond
    let evaluations = sampleCount * repetitions
    #expect(checksum > 0)
    print(
        "BENCHMARK: \(evaluations) seven-card evaluations in \(seconds) seconds; \(Int(Double(evaluations) / seconds)) evaluations/second; checksum=\(checksum)"
    )
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["POKERCORE_BENCHMARK"] == "1"))
func equityCalculatorThroughput() throws {
    let cards: (String) -> [Card] = { $0.split(separator: " ").compactMap { Card(String($0)) } }
    let hero = cards("Ah Jh")
    let board = cards("Kh 9h 4c")
    let range = StandardRanges.opening(for: .button)
    let iterations = 40
    let samplesPerCall = 1_500
    let nanosecondsPerSecond = 1_000_000_000.0
    let attosecondsPerSecond = nanosecondsPerSecond * nanosecondsPerSecond
    // Warm-up.
    var warmupRng = SeededGenerator(seed: 1)
    _ = try EquityCalculator.calculate(
        hero: hero, board: board, opponents: [.range(range)],
        sampleCount: samplesPerCall, exactThreshold: 0, using: &warmupRng)
    let clock = ContinuousClock()
    let start = clock.now
    var sum = 0.0
    for i in 0..<iterations {
        var rng = SeededGenerator(seed: UInt64(i + 1))
        let eq = try EquityCalculator.calculate(
            hero: hero, board: board, opponents: [.range(range)],
            sampleCount: samplesPerCall, exactThreshold: 0, using: &rng)
        sum += eq.equity
    }
    let elapsed = start.duration(to: clock.now).components
    let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / attosecondsPerSecond
    let totalSamples = iterations * samplesPerCall
    #expect(sum > 0)
    print(
        "BENCHMARK: \(totalSamples) flop range-equity samples in \(seconds) seconds; \(Int(Double(totalSamples) / seconds)) samples/second; avg=\(sum / Double(iterations))"
    )
}
