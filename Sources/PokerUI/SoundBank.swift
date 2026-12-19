import Foundation
import PokerCore

/// The quiet cues used by the table. Chips going in (a call, a bet or a raise) are one coin
/// sound in four sizes, with a heavier one of its own when a player puts in everything.
public enum SoundKind: CaseIterable, Sendable {
    case deal, flip, check, coinsSmall, coinsMedium, coinsLarge, coinsHuge, allIn, fold, turn, tick, win, slide
    public var duration: TimeInterval {
        switch self {
        case .deal: SoundBank.dealDuration
        case .flip: SoundBank.flipDuration
        case .check: SoundBank.checkDuration
        case .allIn: SoundBank.allInCoins.duration
        case .tick: SoundBank.tickDuration
        case .slide: SoundBank.slideCoins.duration
        case .coinsSmall: SoundBank.smallCoins.duration
        case .coinsMedium: SoundBank.mediumCoins.duration
        case .coinsLarge: SoundBank.largeCoins.duration
        case .coinsHuge: SoundBank.hugeCoins.duration
        case .fold: SoundBank.foldDuration
        case .turn: SoundBank.turnDuration
        case .win: SoundBank.winDuration
        }
    }
}

/// Deterministic, file-free signed 16-bit mono synthesis and little-endian WAV encoding.
public enum SoundBank {
    public static let sampleRate = 44_100
    public static let maximumPeak = 0.35
    public static let opponentVolumeRatio = 0.55
    public static let dealDuration = 0.190
    public static let flipDuration = 0.090
    public static let tickDuration = 0.050
    public static let checkDuration = 0.200
    public static let foldDuration = 0.300
    public static let turnDuration = 0.220
    public static let winDuration = 0.300
    public static let maximumVoices = 2
    public static let flipVoices = 3
    public static func voiceCount(for kind: SoundKind) -> Int { kind == .flip ? flipVoices : maximumVoices }
    public static let turnFrequency = 520.0
    public static let winEndFrequency = 620.0
    public static let toneLevel = 0.12
    public static let toneAttack = 0.25
    public static let decayPower = 2.0
    public static let noiseSeed: UInt64 = 0xFE17
    public static let bitsPerSample: UInt16 = 16
    public static let channels: UInt16 = 1
    public static let bytesPerSample = bitsPerSample / UInt16(UInt8.bitWidth)
    public static let pcmFormat: UInt16 = 1
    public static let formatChunkSize: UInt32 = 16
    public static let riffOverhead: UInt32 = 36
    private static let twoPi = 2 * Double.pi
    private static let pairCount = 2.0

    // Coins, heard whenever chips go in: small discs landing one after another. A call, a bet
    // and a raise share the sound; the more chips, the more coins, the longer and the fuller.
    /// One size of the sound: when each coin lands (seconds), the pitch it rings at (Hz) and its
    /// loudness against the first; how long the whole cue lasts; and its level. The gaps are
    /// uneven and the pitches differ so it reads as several coins, not one repeated.
    struct CoinFall {
        let strikes: [(start: Double, pitch: Double, level: Double)]
        let duration: Double
        let level: Double
    }
    static let smallCoins = CoinFall(
        strikes: [(0.000, 4_300, 1.00), (0.058, 5_250, 0.80)], duration: 0.200, level: 0.065)
    static let mediumCoins = CoinFall(
        strikes: [(0.000, 4_300, 1.00), (0.052, 5_250, 0.80), (0.118, 4_750, 0.90), (0.176, 5_900, 0.60)],
        duration: 0.340, level: 0.075)
    static let largeCoins = CoinFall(
        strikes: [
            (0.000, 4_300, 1.00), (0.046, 5_250, 0.80), (0.098, 4_750, 0.90), (0.139, 5_900, 0.65),
            (0.197, 4_500, 0.85), (0.262, 5_500, 0.70), (0.338, 4_950, 0.55),
        ], duration: 0.520, level: 0.085)
    static let hugeCoins = CoinFall(
        strikes: [
            (0.000, 4_300, 1.00), (0.040, 5_250, 0.85), (0.085, 4_750, 0.95), (0.118, 5_900, 0.70),
            (0.166, 4_500, 0.90), (0.207, 5_600, 0.75), (0.262, 4_100, 0.95), (0.305, 5_050, 0.70),
            (0.371, 4_650, 0.80), (0.448, 5_750, 0.60), (0.540, 4_900, 0.50),
        ], duration: 0.720, level: 0.095)
    /// Everything going in: the stack is pushed forward (a short swell of air noise) and the
    /// largest fall of coins follows it, a little louder than any ordinary bet.
    public static let allInPushLead = 0.120
    static let allInPush = Sweep(
        passes: [(0.000, 0.300)], restingCentre: 600, centreClimb: 1_500, smoothing: 0.45, level: 0.12)
    static let allInCoins = CoinFall(
        strikes: hugeCoins.strikes.map { ($0.start + allInPushLead, $0.pitch, $0.level) },
        duration: hugeCoins.duration + allInPushLead, level: 0.105)
    /// A pot going to an opponent: chips dragged away. Lower, duller and quieter than chips going
    /// in, evenly spaced, over a faint bed of air noise.
    static let slideCoins = CoinFall(
        strikes: [
            (0.020, 2_700, 0.80), (0.075, 3_100, 1.00), (0.130, 2_900, 0.90), (0.185, 3_300, 0.75),
            (0.240, 2_800, 0.55),
        ], duration: 0.360, level: 0.045)
    static let slideBed = Sweep(
        passes: [(0.000, 0.340)], restingCentre: 700, centreClimb: 900, smoothing: 0.35, level: 0.05)
    /// Seconds between the board cards of one street turning over.
    public static let flipSpacing = 0.110

    /// The most chips, in big blinds, that still get each size; anything above the last is huge.
    /// Calling the blind is small, an opening raise medium, a re-raise large.
    public static let smallCoinsBigBlinds = 2
    public static let mediumCoinsBigBlinds = 8
    public static let largeCoinsBigBlinds = 25

    /// The size of the coin sound for this many chips going in.
    /// `bigBlind` is the hand's: a tournament's blinds rise, and the sound follows the bet's size in big blinds.
    public static func coins(forChips paid: Int, bigBlind: Int = TableSettings.bigBlind) -> SoundKind {
        if paid <= smallCoinsBigBlinds * bigBlind { return .coinsSmall }
        if paid <= mediumCoinsBigBlinds * bigBlind { return .coinsMedium }
        if paid <= largeCoinsBigBlinds * bigBlind { return .coinsLarge }
        return .coinsHuge
    }
    /// A struck disc rings at pitches that are not whole multiples of one another, and the
    /// higher ones die away sooner: pitch ratio, loudness, and seconds to fall to 1/e.
    static let coinPartials: [(ratio: Double, level: Double, decay: Double)] = [
        (1.00, 1.00, 0.030), (1.52, 0.55, 0.022), (2.29, 0.30, 0.014),
    ]
    /// Seconds for a coin or a tap to reach full level; an instant start would be heard as a click.
    public static let coinStrikeRise = 0.0008
    /// The faint tick of contact under each ring: its level and seconds to fall to 1/e.
    public static let coinContactLevel = 0.5
    public static let coinContactDecay = 0.0025
    /// Seconds over which the tail of the coins or the taps is drawn down so the sound ends on zero.
    public static let coinFadeOut = 0.020

    // Sweeps of air noise through a band that rises and falls: one long pass for a fold (the hand
    // thrown away), two short brighter passes for a deal (two cards coming out).
    /// One recipe: when each pass starts and how long it lasts (seconds), the band centre at the
    /// quiet ends (Hz), how far the centre climbs at the loudest point, the smoothing that removes
    /// hiss (lower removes more), and the level.
    struct Sweep {
        let passes: [(start: Double, length: Double)]
        let restingCentre: Double
        let centreClimb: Double
        let smoothing: Double
        let level: Double
    }
    /// A board card turned face up: one quick bright pass, then the card landing.
    static let flipSweep = Sweep(
        passes: [(0.000, 0.055)], restingCentre: 1_800, centreClimb: 3_200, smoothing: 0.75, level: 0.10)
    /// The landing: when it comes (seconds), its pitch (Hz), its level, and seconds to fall to 1/e.
    public static let flipLandingStart = 0.050
    public static let flipLandingPitch = 950.0
    public static let flipLandingLevel = 0.07
    public static let flipLandingDecay = 0.006
    static let foldSweep = Sweep(
        passes: [(0.000, foldDuration)], restingCentre: 500, centreClimb: 2_600, smoothing: 0.45, level: 0.11)
    /// The second pass starts 20 ms after the first ends, so the two cards are heard apart.
    static let dealSweep = Sweep(
        passes: [(0.000, 0.085), (0.105, 0.085)], restingCentre: 1_000, centreClimb: 2_600, smoothing: 0.60,
        level: 0.11)
    /// Below 1 the loudest point comes before the middle, so a pass leaves more slowly than it arrives.
    public static let sweepPeakSkew = 0.7
    /// Filter damping; lower rings more.
    public static let sweepDamping = 0.5

    // Two taps, heard on a check: a knuckle on the table, twice.
    /// When each tap lands (seconds) and its loudness against the first.
    static let tapStrikes: [(start: Double, level: Double)] = [(0.000, 1.00), (0.105, 0.85)]
    /// The thud of each tap: pitch (Hz), loudness, and seconds to fall to 1/e. Pitched above
    /// 500 Hz because a phone speaker reproduces little below that.
    static let tapPartials: [(pitch: Double, level: Double, decay: Double)] = [
        (520, 1.00, 0.011), (1_150, 0.50, 0.006),
    ]
    /// The dull tick of contact under each thud: how much it is muffled, its level, and its decay.
    public static let tapContactFilter = 0.35
    public static let tapContactLevel = 1.2
    public static let tapContactDecay = 0.004
    public static let tapLevel = 0.13

    // One tick, heard each second when the decision timer is nearly out: a small, dry knock,
    // pitched well above the taps so it is not taken for a check.
    public static let tickPitch = 1_900.0
    public static let tickDecay = 0.006
    public static let tickLevel = 0.07
    /// The tick plays as the timer reaches each of this many last seconds.
    public static let lowTimeSeconds = 3

    public static func samples(for kind: SoundKind) -> [Int16] {
        switch kind {
        case .coinsSmall: return quantized(coinSamples(smallCoins))
        case .coinsMedium: return quantized(coinSamples(mediumCoins))
        case .coinsLarge: return quantized(coinSamples(largeCoins))
        case .coinsHuge: return quantized(coinSamples(hugeCoins))
        case .allIn:
            return quantized(sum(sweepSamples(allInPush, seconds: allInCoins.duration), coinSamples(allInCoins)))
        case .slide:
            return quantized(sum(sweepSamples(slideBed, seconds: slideCoins.duration), coinSamples(slideCoins)))
        case .fold: return quantized(sweepSamples(foldSweep, seconds: foldDuration))
        case .deal: return quantized(sweepSamples(dealSweep, seconds: dealDuration))
        case .flip:
            let landing = strikeSamples(
                start: flipLandingStart, pitch: flipLandingPitch, decay: flipLandingDecay, level: flipLandingLevel,
                seconds: flipDuration)
            return quantized(sum(sweepSamples(flipSweep, seconds: flipDuration), landing))
        case .tick:
            return quantized(
                strikeSamples(start: 0, pitch: tickPitch, decay: tickDecay, level: tickLevel, seconds: tickDuration))
        case .check: return quantized(tapSamples())
        case .turn, .win: return toneSamples(for: kind)
        }
    }

    /// Overlapping rings. Each strike starts its own set of decaying partials.
    private static func coinSamples(_ fall: CoinFall) -> [Double] {
        let count = sampleCount(seconds: fall.duration)
        var random = SeededGenerator(seed: noiseSeed)
        return (0..<count).map { index in
            let time = Double(index) / Double(sampleRate)
            let noise = unitNoise(&random)
            var value = 0.0
            for strike in fall.strikes where time >= strike.start {
                let age = time - strike.start
                let rise = min(1, age / coinStrikeRise)
                var ring = noise * exp(-age / coinContactDecay) * coinContactLevel
                for partial in coinPartials {
                    ring += sin(twoPi * strike.pitch * partial.ratio * age) * exp(-age / partial.decay) * partial.level
                }
                value += ring * rise * strike.level
            }
            let fade = min(1, (fall.duration - time) / coinFadeOut)
            return value * fall.level * fade
        }
    }

    /// Noise through a band-pass filter (Chamberlin state-variable form) whose centre and loudness
    /// follow the same hump in each pass, so it swells, brightens, and falls away with no pitch of its own.
    private static func sweepSamples(_ sweep: Sweep, seconds: Double) -> [Double] {
        let count = sampleCount(seconds: seconds)
        var random = SeededGenerator(seed: noiseSeed)
        var low = 0.0
        var band = 0.0
        var smooth = 0.0
        return (0..<count).map { index in
            let time = Double(index) / Double(sampleRate)
            var hump = 0.0
            for pass in sweep.passes where time >= pass.start && time <= pass.start + pass.length {
                hump = pow(sin(Double.pi * pow((time - pass.start) / pass.length, sweepPeakSkew)), 2)
            }
            let centre = sweep.restingCentre + sweep.centreClimb * hump
            let coefficient = 2 * sin(Double.pi * centre / Double(sampleRate))
            low += coefficient * band
            let high = unitNoise(&random) - low - sweepDamping * band
            band += coefficient * high
            smooth += sweep.smoothing * (band - smooth)
            return smooth * hump * sweep.level
        }
    }

    /// Two short thuds. Each strike starts its own decaying partials over a muffled contact tick.
    private static func tapSamples() -> [Double] {
        let count = sampleCount(seconds: checkDuration)
        var random = SeededGenerator(seed: noiseSeed)
        var contact = 0.0
        return (0..<count).map { index in
            let time = Double(index) / Double(sampleRate)
            contact += tapContactFilter * (unitNoise(&random) - contact)
            var value = 0.0
            for strike in tapStrikes where time >= strike.start {
                let age = time - strike.start
                let rise = min(1, age / coinStrikeRise)
                var thud = contact * exp(-age / tapContactDecay) * tapContactLevel
                for partial in tapPartials {
                    thud += sin(twoPi * partial.pitch * age) * exp(-age / partial.decay) * partial.level
                }
                value += thud * rise * strike.level
            }
            let fade = min(1, (checkDuration - time) / coinFadeOut)
            return value * tapLevel * fade
        }
    }

    /// One struck note that dies away, faded to silence at the end of the cue.
    private static func strikeSamples(
        start: Double, pitch: Double, decay: Double, level: Double, seconds: Double
    ) -> [Double] {
        (0..<sampleCount(seconds: seconds)).map { index in
            let time = Double(index) / Double(sampleRate)
            guard time >= start else { return 0 }
            let age = time - start
            let rise = min(1, age / coinStrikeRise)
            let fade = min(1, (seconds - time) / coinFadeOut)
            return sin(twoPi * pitch * age) * exp(-age / decay) * rise * fade * level
        }
    }

    /// Two layers of one cue, sample by sample. Both are built for the same length.
    private static func sum(_ first: [Double], _ second: [Double]) -> [Double] {
        zip(first, second).map { $0 + $1 }
    }

    private static func sampleCount(seconds: Double) -> Int {
        Int((seconds * Double(sampleRate)).rounded())
    }

    /// Uniform noise in -1...1.
    private static func unitNoise(_ random: inout SeededGenerator) -> Double {
        Double(random.next()) / Double(UInt64.max) * 2 - 1
    }

    /// Every cue starts and ends on silence and stays under the shared peak, whatever its recipe.
    private static func quantized(_ values: [Double]) -> [Int16] {
        values.indices.map { index in
            guard index > 0, index < values.count - 1 else { return 0 }
            return Int16((max(-maximumPeak, min(maximumPeak, values[index])) * Double(Int16.max)).rounded())
        }
    }

    /// The two plain tones: one note for the player's turn, two rising notes for a win.
    private static func toneSamples(for kind: SoundKind) -> [Int16] {
        let count = sampleCount(seconds: kind.duration)
        return (0..<count).map { index in
            guard index > 0, index < count - 1 else { return 0 }
            let progress = Double(index) / Double(count - 1)
            let time = Double(index) / Double(sampleRate)
            let value: Double
            switch kind {
            case .turn:
                value = sin(twoPi * turnFrequency * time) * envelope(progress, attack: toneAttack) * toneLevel
            case .win:
                let phase = (progress * pairCount).truncatingRemainder(dividingBy: 1)
                let frequency = progress < 1 / pairCount ? turnFrequency : winEndFrequency
                value = sin(twoPi * frequency * time) * envelope(phase, attack: toneAttack) * toneLevel
            default:
                // Every other cue is built by its own function above; never reached from samples(for:).
                value = 0
            }
            return Int16((max(-maximumPeak, min(maximumPeak, value)) * Double(Int16.max)).rounded())
        }
    }
    private static func envelope(_ progress: Double, attack: Double) -> Double {
        if progress < attack { return pow(sin(progress / attack * Double.pi / 2), 2) }
        return pow((1 - progress) / (1 - attack), decayPower)
    }
    public static func wav(samples: [Int16]) -> Data {
        var data = Data()
        func tag(_ value: String) { data.append(contentsOf: value.utf8) }
        func append<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        let byteCount = UInt32(samples.count) * UInt32(bytesPerSample)
        tag("RIFF")
        append(riffOverhead + byteCount)
        tag("WAVE")
        tag("fmt ")
        append(formatChunkSize)
        append(pcmFormat)
        append(channels)
        append(UInt32(sampleRate))
        append(UInt32(sampleRate) * UInt32(bytesPerSample) * UInt32(channels))
        append(bytesPerSample * channels)
        append(bitsPerSample)
        tag("data")
        append(byteCount)
        for sample in samples { append(sample) }
        return data
    }
}

/// Injectable playback boundary. Tests and renders use the silent implementation by default.
@MainActor public protocol SoundPlaying: AnyObject {
    func play(_ kind: SoundKind, volume: Double, delay: TimeInterval)
    func stop()
}

/// No synthesis, audio session, or playback side effects.
@MainActor public final class SilentSoundPlayer: SoundPlaying {
    public init() {}
    public func play(_ kind: SoundKind, volume: Double, delay: TimeInterval) {}
    public func stop() {}
}

/// Consumes each engine event once and turns it into the cues for it.
@MainActor final class SessionSounds {
    private let player: any SoundPlaying
    var enabled: Bool
    private var cursor = 0
    /// Chips each seat still has behind, so a bet that empties a stack is heard as all-in.
    private var stacks: [Int] = []
    private var potHeard = false
    private var bigBlind = TableSettings.bigBlind
    init(enabled: Bool, player: any SoundPlaying) {
        self.enabled = enabled
        self.player = player
    }
    /// `stacks` are each seat's chips after the blinds are posted.
    func beginHand(stacks: [Int], bigBlind: Int = TableSettings.bigBlind) {
        cursor = 0
        self.stacks = stacks
        self.bigBlind = bigBlind
        potHeard = false
    }
    func consume(_ events: [HandEvent]) {
        guard enabled else { return }
        for event in events.dropFirst(cursor) {
            switch event {
            case .holeCardsDealt(let seat, _) where seat == TableSettings.humanSeat: emit(.deal)
            case .streetDealt(_, let cards):
                for index in cards.indices { emit(.flip, delay: Double(index) * SoundBank.flipSpacing) }
            case .action(let seat, _, let action, let paid, _):
                let volume = seat == TableSettings.humanSeat ? 1 : SoundBank.opponentVolumeRatio
                switch action {
                case .check: emit(.check, volume: volume)
                case .fold: emit(.fold, volume: volume)
                case .call, .bet, .raise: emit(chipsCue(seat: seat, paid: paid), volume: volume)
                }
            case .potAwarded where !potHeard:
                // One cue for the end of the hand, however many pots there are: the win if any
                // of them came to the player, otherwise the chips going elsewhere.
                potHeard = true
                let playerWon = events.contains { event in
                    if case .potAwarded(_, let seat, _) = event { return seat == TableSettings.humanSeat }
                    return false
                }
                emit(playerWon ? .win : .slide)
            default: break
            }
        }
        cursor = events.count
    }
    func humanTurn() { emit(.turn) }
    func timerLow() { emit(.tick) }
    func stop() { player.stop() }
    private func chipsCue(seat: Int, paid: Int) -> SoundKind {
        guard stacks.indices.contains(seat) else { return SoundBank.coins(forChips: paid, bigBlind: bigBlind) }
        stacks[seat] -= paid
        return stacks[seat] <= 0 && paid > 0 ? .allIn : SoundBank.coins(forChips: paid, bigBlind: bigBlind)
    }
    private func emit(_ kind: SoundKind, volume: Double = 1, delay: TimeInterval = 0) {
        guard enabled else { return }
        player.play(kind, volume: volume, delay: delay)
    }
}

/// Reserves two audio lanes without delaying game work or cutting off a cue that is still sounding.
struct SoundSchedule {
    struct Reservation {
        let playerIndex: Int
        let prepareAt: TimeInterval
        let start: TimeInterval
        let end: TimeInterval
    }
    /// A small hardware scheduling lead; two cues asked for a set time apart still start that far apart.
    static let playbackLead = 0.010
    private var lanes = Array(repeating: TimeInterval.zero, count: SoundBank.maximumVoices)
    private var players: [SoundKind: [TimeInterval]] = [:]
    private var lastNow: TimeInterval?

    mutating func reset() {
        lanes = Array(repeating: TimeInterval.zero, count: SoundBank.maximumVoices)
        players = [:]
        lastNow = nil
    }

    mutating func reserve(_ kind: SoundKind, now: TimeInterval, delay: TimeInterval) -> Reservation {
        // Guard against AVAudioSession interruption/route change resetting deviceCurrentTime backwards.
        if let previous = lastNow, now < previous || lanes.contains(where: { $0 > now + 30 }) {
            reset()
        }
        lastNow = now
        let count = SoundBank.voiceCount(for: kind)
        var available = players[kind] ?? Array(repeating: TimeInterval.zero, count: count)
        if available.count != count { available = Array(repeating: TimeInterval.zero, count: count) }
        let lane = lanes.indices.min { lanes[$0] < lanes[$1] }!
        let player = available.indices.min { available[$0] < available[$1] }!
        let prepareAt = max(now, available[player])
        let start = max(now + delay + Self.playbackLead, lanes[lane], prepareAt + Self.playbackLead)
        let end = start + kind.duration
        available[player] = end
        players[kind] = available
        lanes[lane] = end
        return Reservation(playerIndex: player, prepareAt: prepareAt, start: start, end: end)
    }
}
