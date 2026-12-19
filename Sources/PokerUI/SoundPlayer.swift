import AVFoundation
import Foundation

/// Prepares sounds off the game path, then reuses players across sessions with interruption recovery.
@MainActor public final class SoundPlayer: SoundPlaying {
    private var players: [SoundKind: [AVAudioPlayer]] = [:]
    private var schedule = SoundSchedule()
    private var pending: [(kind: SoundKind, volume: Double, delay: TimeInterval)] = []
    private var ready = false
    private var stopped = false
    private var preparation: Task<Void, Never>?
    private var reuseTasks: [UUID: Task<Void, Never>] = [:]
    #if os(iOS)
        private var observerTasks: [Task<Void, Never>] = []
    #endif
    public init() {
        #if os(iOS)
            let interruption = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(
                    named: AVAudioSession.interruptionNotification)
                {
                    guard let self else { break }
                    self.handleAudioReset()
                }
            }
            let routeChange = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(
                    named: AVAudioSession.routeChangeNotification)
                {
                    guard let self else { break }
                    self.handleAudioReset()
                }
            }
            observerTasks = [interruption, routeChange]
        #endif
        // Nothing is synthesized until the user deals a table with Sounds enabled.
        preparation = Task { [weak self] in
            let bank = await Task.detached(priority: .utility) {
                Dictionary(
                    uniqueKeysWithValues: SoundKind.allCases.map {
                        ($0, SoundBank.wav(samples: SoundBank.samples(for: $0)))
                    })
            }.value
            guard let self, !Task.isCancelled else { return }
            #if os(iOS)
                do { try AVAudioSession.sharedInstance().setCategory(.ambient) } catch { return }
            #endif
            for kind in SoundKind.allCases {
                let count = SoundBank.voiceCount(for: kind)
                self.players[kind] = (0..<count).compactMap { _ in
                    guard let data = bank[kind], let player = try? AVAudioPlayer(data: data) else { return nil }
                    player.prepareToPlay()
                    return player
                }
            }
            self.ready = true
            let pending = self.pending
            self.pending = []
            for cue in pending { self.play(cue.kind, volume: cue.volume, delay: cue.delay) }
        }
    }
    deinit {
        #if os(iOS)
            for task in observerTasks { task.cancel() }
        #endif
    }
    public func resumeForSession() {
        stopped = false
        schedule.reset()
    }
    private func handleAudioReset() {
        schedule.reset()
        for task in reuseTasks.values { task.cancel() }
        reuseTasks = [:]
        #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        #endif
        for player in players.values.flatMap({ $0 }) { player.prepareToPlay() }
    }
    public func play(_ kind: SoundKind, volume: Double, delay: TimeInterval) {
        guard !stopped else { return }
        guard ready else {
            pending.append((kind, volume, delay))
            return
        }
        guard let candidates = players[kind], candidates.count == SoundBank.voiceCount(for: kind) else { return }
        let now = candidates[0].deviceCurrentTime
        let reservation = schedule.reserve(kind, now: now, delay: delay)
        let player = candidates[reservation.playerIndex]
        if reservation.prepareAt <= now {
            start(player, reservation: reservation, volume: volume)
        } else {
            // Only unusually fast sequences need to await player reuse. The game never awaits this task.
            let id = UUID()
            reuseTasks[id] = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(reservation.prepareAt - now)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.reuseTasks[id] = nil
                self.start(player, reservation: reservation, volume: volume)
            }
        }
    }
    private func start(_ player: AVAudioPlayer, reservation: SoundSchedule.Reservation, volume: Double) {
        // Do not replay stale cues after the app or audio device was suspended.
        guard !stopped, player.deviceCurrentTime <= reservation.start else { return }
        player.currentTime = 0
        player.volume = Float(max(0, min(1, volume)))
        player.play(atTime: reservation.start)
    }
    public func stop() {
        stopped = true
        pending = []
        for task in reuseTasks.values { task.cancel() }
        reuseTasks = [:]
        schedule.reset()
        for player in players.values.flatMap({ $0 }) { player.stop() }
    }
}
