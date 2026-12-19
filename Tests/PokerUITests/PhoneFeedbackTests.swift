import Foundation
import PokerCore
@testable import PokerUI
import Testing

private enum FeedbackLimits {
    static let hands = 30
    static let decisions = 200
    static let seeds: Range<UInt64> = 0..<100
    static let seed: UInt64 = 7
    static let firstHumanButton = 3
    static let bustedStack = 1
    static let timerElapsed = 2.25
    static let chartVisit = 60.0
    static let beforeExpiry = 0.01
    static let dormantSleep = 3_600.0
    static let opponentPause = 0.01
    static let cueDelay = 0.060
    static let wavHeaderSize = 44
    static let riffSizeOffset = 4
    static let formatOffset = 20
    static let channelOffset = 22
    static let rateOffset = 24
    static let bitsOffset = 34
    static let dataLengthOffset = 40
    static let durationTolerance = 0.001
}

private func feedbackSettings(_ buyIn: BuyIn = .standard) -> TableSettings {
    var settings = TableSettings()
    settings.buyIn = buyIn
    settings.timer = .off
    settings.coach = .off
    return settings
}

@MainActor private func finishFeedbackHand(_ session: GameSession) async throws {
    for _ in 0..<FeedbackLimits.decisions {
        if session.isComplete { return }
        try #require(session.errorMessage == nil)
        let legal = try #require(session.humanLegalActions)
        await session.act(legal.canCheck ? .check : .call)
    }
    Issue.record("Hand failed to finish")
}

@Test(arguments: BuyIn.allCases) func buyInSettingsRoundTrip(_ buyIn: BuyIn) throws {
    for enabled in [true, false] {
        var settings = feedbackSettings(buyIn)
        settings.sounds = enabled
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(TableSettings.self, from: data) == settings)
        #expect(settings.startingStack == buyIn.rawValue * TableSettings.bigBlind)
    }
}

@MainActor @Test func oldSavedSettingsKeepPreferencesAndDefaultNewFields() throws {
    let suite = "PokerTrainer.legacy.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var original = feedbackSettings()
    original.timer = .eight
    original.opponents[0].name = "Saved name"
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
    json.removeValue(forKey: "buyIn")
    json.removeValue(forKey: "sounds")
    let legacy = try JSONSerialization.data(withJSONObject: json)
    defaults.set(legacy, forKey: "PokerTrainer.tableSettings.v1")
    let store = SettingsStore(defaults: defaults)
    #expect(store.settings == original)
    #expect(store.settings.tableKind == .mixed)
    #expect(store.settings.buyIn == .standard && store.settings.sounds)
    store.settings.buyIn = .deep
    store.settings.sounds = false
    #expect(SettingsStore(defaults: defaults).settings == store.settings)
}

@MainActor @Test(arguments: BuyIn.allCases) func everySeatStartsAtChosenDepth(_ buyIn: BuyIn) throws {
    let settings = feedbackSettings(buyIn)
    let session = try GameSession(settings: settings, actionPause: 0, boardPause: 0)
    #expect(session.seats.count == TableRules.trainerSeats)
    #expect(session.seats.allSatisfy { $0.stack == settings.startingStack })
    session.stop()
}

@MainActor @Test(arguments: BuyIn.allCases) func topUpUsesChosenDepth(_ buyIn: BuyIn) async throws {
    let settings = feedbackSettings(buyIn)
    var exercised = false
    for seed in FeedbackLimits.seeds where !exercised {
        let stacks =
            [FeedbackLimits.bustedStack] + Array(repeating: settings.startingStack, count: TableRules.trainerSeats - 1)
        let session = try GameSession(
            settings: settings, seed: seed, actionPause: 0, boardPause: 0,
            initialStacks: stacks)
        await session.startHand()
        try await finishFeedbackHand(session)
        if session.needsTopUp {
            let result = session.handNetResult
            let before = session.seats.reduce(0) { $0 + $1.stack }
            session.topUp()
            #expect(session.seats[TableSettings.humanSeat].stack == settings.startingStack)
            #expect(session.seats.reduce(0) { $0 + $1.stack } == before + settings.startingStack)
            #expect(session.handNetResult == result)
            session.topUp()
            #expect(session.seats[TableSettings.humanSeat].stack == settings.startingStack)
            exercised = true
        }
        session.stop()
    }
    #expect(exercised)
}

@MainActor @Test func thirtyShortHandsConserveChipsAndRecordExactlyOnce() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let history = HistoryStore(directory: directory)
    let settings = feedbackSettings(.short)
    let session = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: 0, boardPause: 0, historyStore: history)
    defer { session.stop() }
    var total = settings.startingStack * TableRules.trainerSeats
    var added = 0
    for hand in 1...FeedbackLimits.hands {
        if session.needsTopUp {
            session.topUp()
            total += settings.startingStack
            added += settings.startingStack
        }
        let refills =
            session.seats.filter { $0.id != TableSettings.humanSeat && $0.stack == 0 }.count * settings.startingStack
        total += refills
        added += refills
        let humanStart = session.seats[TableSettings.humanSeat].stack
        await session.startHand()
        for _ in 0..<FeedbackLimits.decisions {
            #expect(session.seats.reduce(session.pot) { $0 + $1.stack } == total)
            if session.isComplete { break }
            let legal = try #require(session.humanLegalActions)
            await session.act(legal.canCheck ? .check : .call)
        }
        try #require(session.isComplete)
        #expect(session.errorMessage == nil)
        #expect(history.records.count == hand)
        let record = try #require(history.records.first { $0.handNumber == hand })
        #expect(record.netChips == session.seats[TableSettings.humanSeat].stack - humanStart)
        await session.continueAfterReview()
        #expect(history.records.count == hand)
    }
    #expect(added > 0)
}

@Test(arguments: SoundKind.allCases) func synthesizedSoundsHaveSoftEdgesAndValidWAV(_ kind: SoundKind) throws {
    let samples = SoundBank.samples(for: kind)
    try #require(!samples.isEmpty)
    #expect(
        abs(Double(samples.count) / Double(SoundBank.sampleRate) - kind.duration) <= FeedbackLimits.durationTolerance)
    #expect(samples.first == 0 && samples.last == 0)
    let peak = samples.map { abs(Int($0)) }.max()!
    #expect(peak > 0)
    #expect(Double(peak) <= Double(Int16.max) * SoundBank.maximumPeak)
    #expect(samples == SoundBank.samples(for: kind))
    let wav = SoundBank.wav(samples: samples)
    #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
    #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
    #expect(String(decoding: wav[12..<16], as: UTF8.self) == "fmt ")
    #expect(String(decoding: wav[36..<40], as: UTF8.self) == "data")
    func read(_ offset: Int, bytes: Int) -> Int {
        (0..<bytes).reduce(0) { $0 | Int(wav[offset + $1]) << ($1 * UInt8.bitWidth) }
    }
    #expect(read(FeedbackLimits.riffSizeOffset, bytes: 4) == wav.count - 8)
    #expect(read(FeedbackLimits.formatOffset, bytes: 2) == Int(SoundBank.pcmFormat))
    #expect(read(FeedbackLimits.channelOffset, bytes: 2) == Int(SoundBank.channels))
    #expect(read(FeedbackLimits.rateOffset, bytes: 4) == SoundBank.sampleRate)
    #expect(read(FeedbackLimits.bitsOffset, bytes: 2) == Int(SoundBank.bitsPerSample))
    #expect(read(FeedbackLimits.dataLengthOffset, bytes: 4) == samples.count * Int(SoundBank.bytesPerSample))
    #expect(wav.count == FeedbackLimits.wavHeaderSize + samples.count * Int(SoundBank.bytesPerSample))
}

@MainActor private final class RecordingSounds: SoundPlaying {
    struct Cue: Equatable {
        let kind: SoundKind
        let volume: Double
        let delay: TimeInterval
    }
    var cues: [Cue] = []
    func play(_ kind: SoundKind, volume: Double, delay: TimeInterval) {
        cues.append(.init(kind: kind, volume: volume, delay: delay))
    }
    func stop() {}
}

@MainActor @Test(arguments: [true, false]) func scriptedHandSoundsFollowEventsOnce(enabled: Bool) throws {
    let recorder = RecordingSounds()
    let sounds = SessionSounds(enabled: enabled, player: recorder)
    let settings = feedbackSettings()
    let players = (0..<TableRules.trainerSeats).map {
        TablePlayer(id: String($0), displayName: "Seat \($0)", stack: settings.startingStack)
    }
    var engine = try TableEngine(
        players: players,
        configuration: .init(
            smallBlind: TableSettings.smallBlind,
            bigBlind: TableSettings.bigBlind, startingStack: settings.startingStack),
        initialButton: FeedbackLimits.firstHumanButton)
    try engine.startHand(seed: FeedbackLimits.seed)
    sounds.beginHand(stacks: engine.snapshot().seats.map(\.stack))
    sounds.consume(engine.events)
    sounds.humanTurn()
    func consume() {
        sounds.consume(engine.events)
        sounds.consume(engine.events)
    }
    func act(_ action: PlayerAction) throws {
        try engine.apply(action, by: #require(engine.actingSeat))
        consume()
    }
    // Six players see the flop, then only the human and one caller continue.
    for _ in 0..<(TableRules.trainerSeats - 1) { try act(.call) }
    try act(.check)
    try engine.advance()
    consume()
    try act(.check)
    try act(.check)
    sounds.humanTurn()
    let pot = engine.snapshot().potTotal
    try act(.bet(pot))
    try act(.call)
    for _ in 0..<(TableRules.trainerSeats - 2) { try act(.fold) }
    try engine.advance()
    consume()
    sounds.humanTurn()
    try act(.bet(TableSettings.bigBlind))
    try act(.fold)
    #expect(engine.state == .complete)
    if enabled {
        let expected: [SoundKind] =
            [.deal, .turn] + Array(repeating: .coinsSmall, count: TableRules.trainerSeats - 1) + [
                .check, .flip, .flip, .flip, .check, .check, .turn, .coinsMedium, .coinsMedium,
            ] + Array(repeating: .fold, count: TableRules.trainerSeats - 2) + [
                .flip, .turn, .coinsSmall, .fold, .win,
            ]
        #expect(recorder.cues.map(\.kind) == expected)
        // The three flop cards turn over one after another; the turn card and every other cue are immediate.
        let flips = recorder.cues.filter { $0.kind == .flip }.map(\.delay)
        #expect(flips == [0, SoundBank.flipSpacing, 2 * SoundBank.flipSpacing, 0])
        #expect(recorder.cues.filter { $0.kind != .flip }.allSatisfy { $0.delay == 0 })
        #expect(recorder.cues.filter { $0.kind == .fold }.allSatisfy { $0.volume == SoundBank.opponentVolumeRatio })
        #expect(recorder.cues.filter { $0.kind == .turn || $0.kind == .win }.allSatisfy { $0.volume == 1 })
    } else {
        #expect(recorder.cues.isEmpty)
    }
}

@MainActor @Test(arguments: [true, false]) func sessionRoutesSoundsAndDoesNotRepeatTurnOnChartClose(enabled: Bool)
    async throws
{
    let recorder = RecordingSounds()
    var settings = feedbackSettings()
    settings.sounds = enabled
    let session = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: 0, boardPause: 0,
        initialButton: FeedbackLimits.firstHumanButton, soundPlayer: recorder)
    defer { session.stop() }
    await session.startHand()
    if enabled { #expect(recorder.cues.map(\.kind) == [.deal, .turn]) }
    session.openChart()
    session.closeChart()
    if enabled { #expect(recorder.cues.map(\.kind) == [.deal, .turn]) }
    await session.act(.fold)
    if enabled { #expect(recorder.cues.dropFirst(2).first?.kind == .fold) } else { #expect(recorder.cues.isEmpty) }
}

private final class FeedbackTime: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = 0.0
    func now() -> TimeInterval { lock.withLock { instant } }
    func advance(_ seconds: TimeInterval) { lock.withLock { instant += seconds } }
    var clock: SessionClock {
        SessionClock(
            now: { self.now() }, sleep: { _ in try await Task.sleep(for: .seconds(FeedbackLimits.dormantSleep)) })
    }
}

@MainActor @Test func chartMarksCurrentSeatAndHandAndPreservesFractionalDeadline() async throws {
    let time = FeedbackTime()
    var settings = feedbackSettings()
    settings.timer = .eight
    let session = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: 0, boardPause: 0,
        clock: time.clock, initialButton: FeedbackLimits.firstHumanButton)
    defer { session.stop() }
    await session.startHand()
    #expect(session.chartModel.position == .underTheGun)
    #expect(session.chartModel.cards == session.mostRecentStartingHand)
    #expect(session.chartModel.markedHand == (try HandClass(cards: session.seats[TableSettings.humanSeat].cards)))
    let example = TableChartModel(position: .cutoff, cards: [Card("As")!, Card("Ks")!])
    #expect(example.summary == "You are in the cutoff with ace king suited (same suit).")
    time.advance(FeedbackLimits.timerElapsed)
    session.openChart()
    session.openChart()
    let before = session.snapshot
    let remaining = Double(settings.timer.rawValue) - FeedbackLimits.timerElapsed
    #expect(session.timeRemaining == Int(ceil(remaining)))
    time.advance(FeedbackLimits.chartVisit)
    #expect(await session.updateTimer() == false)
    await session.act(.fold)
    #expect(session.snapshot == before && session.handReview.isEmpty)
    session.closeChart()
    session.closeChart()
    time.advance(remaining - FeedbackLimits.beforeExpiry)
    #expect(await session.updateTimer() == false)
    #expect(session.snapshot == before)
    time.advance(FeedbackLimits.beforeExpiry)
    #expect(await session.updateTimer())
    #expect(session.seats[TableSettings.humanSeat].folded)
    let model = session.chartModel
    session.openChart()
    session.closeChart()
    #expect(session.chartModel == model)
}

private actor FirstPause {
    private var entered = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?
    func pause() async {
        guard !entered else { return }
        entered = true
        await withCheckedContinuation { continuation in
            waiter = continuation
            observer?.resume()
            observer = nil
        }
    }
    func reached() async {
        if entered { return }
        await withCheckedContinuation { observer = $0 }
    }
    func resume() {
        waiter?.resume()
        waiter = nil
    }
}

@MainActor @Test(arguments: [true, false]) func chartDuringOpponentTurnKeepsExactlyTheSameActions(
    closeBeforeHuman: Bool
) async throws {
    let gate = FirstPause()
    let time = FeedbackTime()
    let clock = SessionClock(
        now: { time.now() },
        sleep: { duration in
            if duration == FeedbackLimits.opponentPause {
                await gate.pause()
            } else {
                try await Task.sleep(for: .seconds(FeedbackLimits.dormantSleep))
            }
        })
    var settings = feedbackSettings()
    settings.timer = .eight
    let recorded = RecordingSounds()
    let expected = RecordingSounds()
    let session = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: FeedbackLimits.opponentPause,
        boardPause: 0, clock: clock, inputGuard: 0, soundPlayer: recorded)
    let baseline = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: 0, boardPause: 0,
        clock: time.clock, soundPlayer: expected)
    defer {
        session.stop()
        baseline.stop()
    }
    let dealing = Task { await session.startHand() }
    await gate.reached()
    try #require(session.actingSeat != TableSettings.humanSeat)
    session.openChart()
    if closeBeforeHuman { session.closeChart() }
    await gate.resume()
    await dealing.value
    await baseline.startHand()
    #expect(session.snapshot == baseline.snapshot)
    #expect(recorded.cues == expected.cues)
    if !closeBeforeHuman {
        time.advance(FeedbackLimits.chartVisit)
        #expect(await session.updateTimer() == false)
        session.closeChart()
        #expect(session.timeRemaining == settings.timer.rawValue)
    }
    await session.act(.fold)
    await baseline.act(.fold)
    #expect(session.snapshot == baseline.snapshot)
    #expect(recorded.cues == expected.cues)
}

@MainActor @Test func chipsGoingInPickTheCoinSizeAndThePotIsHeardOnce() throws {
    let potSize = 12
    let blind = TableSettings.bigBlind
    let sizes: [(paid: Int, kind: SoundKind)] = [
        (1, .coinsSmall), (SoundBank.smallCoinsBigBlinds * blind, .coinsSmall),
        (SoundBank.smallCoinsBigBlinds * blind + 1, .coinsMedium),
        (SoundBank.mediumCoinsBigBlinds * blind, .coinsMedium),
        (SoundBank.mediumCoinsBigBlinds * blind + 1, .coinsLarge),
        (SoundBank.largeCoinsBigBlinds * blind, .coinsLarge),
        (SoundBank.largeCoinsBigBlinds * blind + 1, .coinsHuge),
    ]
    for (paid, kind) in sizes {
        let actions: [PlayerAction] = [.call, .bet(paid), .raise(to: potSize + paid)]
        for action in actions {
            // One chip more than the bet behind: an ordinary bet. Exactly the bet behind: all-in.
            for (behind, expected) in [(paid + 1, kind), (paid, SoundKind.allIn)] {
                let recorder = RecordingSounds()
                let sounds = SessionSounds(enabled: true, player: recorder)
                sounds.beginHand(stacks: [behind, behind])
                sounds.consume([
                    .blindPosted(seat: 1, position: .bigBlind, amount: potSize),
                    .action(seat: 1, street: .preflop, action: action, paid: paid, streetTotal: potSize + paid),
                ])
                #expect(recorder.cues.map(\.kind) == [expected])
                #expect(recorder.cues.allSatisfy { $0.volume == SoundBank.opponentVolumeRatio && $0.delay == 0 })
            }
        }
    }
    let pot = try JSONDecoder().decode(Pot.self, from: Data("{\"amount\":\(potSize),\"eligibleSeats\":[0,1]}".utf8))
    let toOpponent = HandEvent.potAwarded(pot: pot, seat: 1, amount: potSize)
    let toPlayer = HandEvent.potAwarded(pot: pot, seat: TableSettings.humanSeat, amount: potSize)
    // However many pots: the win if any came to the player, otherwise the chips sliding away, once.
    let endings: [(awards: [HandEvent], cue: SoundKind)] = [
        ([toOpponent], .slide), ([toOpponent, toOpponent], .slide), ([toPlayer, toPlayer], .win),
        ([toOpponent, toPlayer], .win),
    ]
    for (awards, cue) in endings {
        let recorder = RecordingSounds()
        let sounds = SessionSounds(enabled: true, player: recorder)
        sounds.beginHand(stacks: [])
        sounds.consume(awards)
        sounds.consume(awards)
        #expect(recorder.cues.map(\.kind) == [cue])
        #expect(recorder.cues.allSatisfy { $0.volume == 1 && $0.delay == 0 })
    }
}

@MainActor @Test func timerTicksOncePerSecondInTheLastSecondsOnly() async throws {
    let recorder = RecordingSounds()
    var settings = feedbackSettings()
    settings.timer = .eight
    let time = FeedbackTime()
    let session = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: 0, boardPause: 0,
        clock: time.clock, initialButton: FeedbackLimits.firstHumanButton, soundPlayer: recorder)
    defer { session.stop() }
    await session.startHand()
    try #require(session.isHumanTurn)
    func ticks() -> Int { recorder.cues.filter { $0.kind == .tick }.count }
    let quietSeconds = Double(settings.timer.rawValue - SoundBank.lowTimeSeconds)
    time.advance(quietSeconds - FeedbackLimits.beforeExpiry)
    #expect(await session.updateTimer() == false)
    #expect(ticks() == 0)
    // Crossing into each of the last seconds ticks once, however often the timer is polled.
    for second in 1...SoundBank.lowTimeSeconds {
        time.advance(second == 1 ? 2 * FeedbackLimits.beforeExpiry : 1)
        #expect(await session.updateTimer() == false)
        #expect(await session.updateTimer() == false)
        #expect(ticks() == second)
    }
    time.advance(1)
    #expect(await session.updateTimer())
    #expect(ticks() == SoundBank.lowTimeSeconds)
}

@MainActor @Test func chartOnLaterStreetsLeavesCoachingAndHistoryAlone() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let history = HistoryStore(directory: directory)
    var settings = feedbackSettings()
    settings.coach = .afterHand
    let session = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: 0, boardPause: 0, historyStore: history)
    defer { session.stop() }
    await session.startHand()
    var sawLaterStreet = false
    var decisions = 0
    let marked = session.chartModel
    for _ in 0..<FeedbackLimits.decisions {
        if session.isComplete { break }
        sawLaterStreet = sawLaterStreet || !session.board.isEmpty
        let before = session.snapshot
        session.openChart()
        session.closeChart()
        #expect(session.snapshot == before)
        #expect(session.chartModel == marked)
        #expect(session.handReview.count == decisions)
        #expect(history.records.isEmpty)
        let legal = try #require(session.humanLegalActions)
        await session.act(legal.canCheck ? .check : .call)
        decisions += 1
    }
    #expect(sawLaterStreet && session.isComplete)
    #expect(session.handReview.count == decisions)
    #expect(history.records.count == 1)
    await session.continueAfterReview()
    session.openChart()
    session.closeChart()
    #expect(session.chartModel == marked)
    #expect(session.handReview.count == decisions && history.records.count == 1)
}

@Test func coinSoundGrowsLongerAndFullerWithItsSize() {
    let sizes: [SoundKind] = [.coinsSmall, .coinsMedium, .coinsLarge, .coinsHuge]
    func energy(_ kind: SoundKind) -> Double {
        SoundBank.samples(for: kind).reduce(0) { $0 + Double($1) * Double($1) }
    }
    for (smaller, larger) in zip(sizes, sizes.dropFirst()) {
        #expect(smaller.duration < larger.duration)
        #expect(energy(smaller) < energy(larger))
    }
}

@Test func soundScheduleKeepsADelayedCueAndLimitsOverlap() {
    var schedule = SoundSchedule()
    let now = 1.0
    let first = schedule.reserve(.coinsSmall, now: now, delay: 0)
    let second = schedule.reserve(.coinsSmall, now: now, delay: FeedbackLimits.cueDelay)
    let turn = schedule.reserve(.turn, now: now, delay: 0)
    #expect(abs(second.start - first.start - FeedbackLimits.cueDelay) < FeedbackLimits.durationTolerance)
    #expect(turn.start >= first.end)
    #expect(first.playerIndex != second.playerIndex)
    var reservations = [first, second, turn]
    for kind in SoundKind.allCases + SoundKind.allCases {
        reservations.append(schedule.reserve(kind, now: now, delay: 0))
    }
    for instant in reservations.map(\.start) {
        let sounding = reservations.filter { $0.start <= instant && $0.end > instant }
        #expect(sounding.count <= SoundBank.maximumVoices)
    }
    // Clock reset backwards (e.g. after AVAudioSession interruption) recovers instead of stalling.
    let afterReset = schedule.reserve(.coinsSmall, now: 0.2, delay: 0)
    #expect(afterReset.prepareAt <= 0.2)
    // Three rapid flop flips use three dedicated voices with no overlap wait.
    var flipSchedule = SoundSchedule()
    let f1 = flipSchedule.reserve(.flip, now: 1.0, delay: 0)
    let f2 = flipSchedule.reserve(.flip, now: 1.0, delay: SoundBank.flipSpacing)
    let f3 = flipSchedule.reserve(.flip, now: 1.0, delay: 2 * SoundBank.flipSpacing)
    #expect(Set([f1.playerIndex, f2.playerIndex, f3.playerIndex]).count == 3)
}

@MainActor @Test func repeatedCoachDismissalDoesNotRepeatTurnOrResetDecision() async throws {
    let recorder = RecordingSounds()
    var settings = feedbackSettings()
    settings.coach = .everyDecision
    settings.timer = .eight
    let time = FeedbackTime()
    let session = try GameSession(
        settings: settings, seed: FeedbackLimits.seed, actionPause: 0, boardPause: 0,
        clock: time.clock, initialButton: FeedbackLimits.firstHumanButton, soundPlayer: recorder)
    defer { session.stop() }
    await session.startHand()
    await session.act(.call)
    try #require(session.reviewPresented)
    await session.continueAfterReview()
    try #require(session.isHumanTurn)
    time.advance(FeedbackLimits.timerElapsed)
    #expect(await session.updateTimer() == false)
    let remaining = session.timeRemaining
    let before = session.snapshot
    let cues = recorder.cues
    await session.continueAfterReview()
    #expect(session.snapshot == before && session.timeRemaining == remaining)
    #expect(recorder.cues == cues)
}
