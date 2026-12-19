import Foundation
import Observation
import PokerCore

/// Main-actor table coordinator. Engine mutations are serialized; policy and equity work run off actor.
@MainActor @Observable public final class GameSession {
    /// Named pacing and bounded-calculation defaults, replaceable in tests.
    public enum Timing {
        public static let opponentPause: TimeInterval = 0.7
        public static let boardPause: TimeInterval = 0.35
        public static let timerTick: TimeInterval = 0.1
        /// Taps are ignored for this long after a new decision appears. Check and Fold share a screen
        /// position, so a second quick tap meant for the last decision must not fold the next one.
        public static let inputGuard: TimeInterval = 0.4
        public static let equitySamples = 1_500
        /// The longest showdown description that fits a seat's one-line label at the caption size.
        public static let seatLabelCharacters = 24
        public static let raiseMultiple = 2.5
        public static let thirds = 3.0
    }
    public static let breakAfterBuyInsDown = 3
    public internal(set) var sessionNetChips = 0
    public internal(set) var breakNote: String?
    public var buyInsDown: Int { sessionNetChips < 0 ? -sessionNetChips / settings.startingStack : 0 }
    @ObservationIgnored var highestBreakLevelShown = 0
    /// Accepted native decisions, qualified fallbacks, and largest reported calculation time.
    public internal(set) var endgameDecisions = 0
    public internal(set) var endgameFallbacks = 0
    public internal(set) var longestEndgameSolveSeconds = 0.0
    public internal(set) var settings: TableSettings
    public var coachLevel: CoachLevel
    @ObservationIgnored let playback = TablePlaybackController()
    @ObservationIgnored let adviceCoordinator = AdviceCoordinator()
    @ObservationIgnored let proMemory = ProMemoryTracker()
    @ObservationIgnored let tournamentController = TournamentController()

    /// True when the player tapped "Skip to next hand" after folding; resets on each new deal.
    public var fastForward: Bool {
        get { playback.fastForward }
        set { playback.fastForward = newValue }
    }
    /// Continuous 0...1 timer progress for smooth timer bar transitions.
    public internal(set) var timeRemainingFraction: Double?
    /// Live mute state, toggleable directly from the table without leaving.
    public internal(set) var isMuted = false
    public func setCoachDepth(_ depth: CoachDepth) { settings.coachDepth = depth }
    public func setCoachModel(_ model: String) { settings.coachModel = model }
    public func toggleStacksInBigBlinds() { settings.showStacksInBigBlinds.toggle() }
    public func toggleMute() {
        isMuted.toggle()
        sounds.enabled = !isMuted
        if isMuted { sounds.stop() }
    }
    /// Skips remaining opponent/board pauses after Hero has folded this hand.
    public func skipToNextHand() {
        guard !isComplete, seats.indices.contains(TableSettings.humanSeat),
            seats[TableSettings.humanSeat].folded
        else { return }
        fastForward = true
    }
    /// Street-by-street readable action log for the expandable table ticker.
    public var streetActionLog: [(street: String, entries: [String])] {
        var groups: [(street: String, entries: [String])] = []
        for event in handEvents {
            guard case .action(let seat, let street, let action, let paid, _) = event else { continue }
            let title: String
            switch street {
            case .preflop: title = "Before the flop"
            case .flop: title = "Flop"
            case .turn: title = "Turn"
            case .river: title = "River"
            case .showdown, .complete: title = "Showdown"
            }
            let name = seat == TableSettings.humanSeat ? "You" : seats[seat].name
            let entry = "\(name): \(Self.actionText(action, paid: paid))"
            if groups.last?.street == title {
                groups[groups.count - 1].entries.append(entry)
            } else {
                groups.append((street: title, entries: [entry]))
            }
        }
        return groups
    }
    /// Short one-line summary of the most recent action on the table.
    public var latestActionSummary: String? {
        guard let last = streetActionLog.last, let entry = last.entries.last else { return nil }
        return "\(last.street) · \(entry)"
    }
    /// Formats a chip amount using the table's current Chips vs Big Blinds toggle.
    public func formatChips(_ chips: Int) -> String {
        ChipFormat.amount(chips, bigBlind: bigBlind, inBigBlinds: settings.showStacksInBigBlinds)
    }
    public internal(set) var snapshot: TableSnapshot
    public internal(set) var seats: [SessionSeat] = []
    public internal(set) var humanLegalActions: LegalActions?
    public internal(set) var timeRemaining: Int?
    public internal(set) var advice: CallAdvice?
    public internal(set) var review: DecisionReview?
    public internal(set) var handReview: [DecisionReview] = []
    public internal(set) var handNetResult = 0
    public internal(set) var reviewPresented = false
    /// On request: you tapped Coach for this decision, so its panel shows until you act.
    public internal(set) var coachRevealed = false
    public internal(set) var result = ""
    public internal(set) var winningCards: [Int: [Card]] = [:]
    public internal(set) var mostRecentStartingHand: [Card] = []
    public internal(set) var handNumber = 0
    public internal(set) var lastActingOpponent: Int?
    public internal(set) var errorMessage: String?
    public internal(set) var isRunning = false
    public internal(set) var chartPresented = false
    @ObservationIgnored var timerPauseReasons: Set<TimerPauseReason> = []
    public var isTimerPaused: Bool { !timerPauseReasons.isEmpty }
    /// Pressure moves the pros used on you this hand, shown once it ends.
    public var handTactics: [TacticNote] {
        get { proMemory.handTactics }
        set { proMemory.handTactics = newValue }
    }
    /// Cards a pro chose to show you when this hand ended, if any.
    public var shownCards: LedgerHand.Shown? {
        get { proMemory.shownCards }
        set { proMemory.shownCards = newValue }
    }
    /// The hand number and kind of each seat's most recent show, which shapes how it plays you next.
    var lastShown: [Int: (hand: Int, kind: ShownHand)] {
        get { proMemory.lastShown }
        set { proMemory.lastShown = newValue }
    }
    /// What the pros have learned about your habits, from every saved hand and this sitting.
    var playerRead: PlayerRead {
        get { proMemory.playerRead }
        set { proMemory.playerRead = newValue }
    }
    @ObservationIgnored var pausedTime: TimeInterval?
    @ObservationIgnored let sounds: SessionSounds
    @ObservationIgnored var engine: TableEngine
    @ObservationIgnored var generator: SeededGenerator
    @ObservationIgnored let clock: SessionClock
    @ObservationIgnored let actionPause: TimeInterval
    @ObservationIgnored let boardPause: TimeInterval
    @ObservationIgnored var timerTask: Task<Void, Never>?
    var adviceTask: Task<Void, Never>? {
        get { adviceCoordinator.adviceTask }
        set { adviceCoordinator.adviceTask = newValue }
    }
    var decisionID: Int {
        get { adviceCoordinator.decisionID }
        set { adviceCoordinator.decisionID = newValue }
    }
    /// Observed: the what-if preview and the coach notes redraw when the chance estimate arrives.
    var decisionSpot: CoachSpot?
    var previewCache: [String: CoachGrade] {
        get { adviceCoordinator.previewCache }
        set { adviceCoordinator.previewCache = newValue }
    }
    var lastWager: PolicyObservation? {
        get { proMemory.lastWager }
        set { proMemory.lastWager = newValue }
    }
    var lastWagerHands: [WeightedCombination]? {
        get { proMemory.lastWagerHands }
        set { proMemory.lastWagerHands = newValue }
    }
    @ObservationIgnored let endgame: (any EndgameEngine)?
    // Internal audit access for deterministic session checks; never sent to an opponent.
    var handEvents: [HandEvent] { engine.events }
    var preflopObservations: [Int: PolicyObservation] {
        get { proMemory.preflopObservations }
        set { proMemory.preflopObservations = newValue }
    }
    var flopObservations: [Int: PolicyObservation] {
        get { proMemory.flopObservations }
        set { proMemory.flopObservations = newValue }
    }
    var solverReviewTask: Task<Void, Never>? {
        get { adviceCoordinator.solverReviewTask }
        set { adviceCoordinator.solverReviewTask = newValue }
    }
    @ObservationIgnored var handStartingStack = 0
    @ObservationIgnored let historyStore: HistoryStore?
    @ObservationIgnored var recordedHandNumber = 0
    @ObservationIgnored var stopped = false
    @ObservationIgnored var deadline: TimeInterval?
    @ObservationIgnored var timedOut = false
    @ObservationIgnored let inputGuard: TimeInterval
    @ObservationIgnored var decisionStarted: TimeInterval = 0
    /// Tournament only: each seat's chips when the current hand was dealt, to place players knocked
    /// out in the same hand (the one who started with more finishes higher).
    var handStartStacks: [Int] {
        get { tournamentController.handStartStacks }
        set { tournamentController.handStartStacks = newValue }
    }
    /// Tournament only: the finishing place of every player already out, by seat.
    public var places: [Int: Int] {
        get { tournamentController.places }
        set { tournamentController.places = newValue }
    }
    /// Tournament only: set when you are out or are the last player left; the table then offers a new
    /// tournament instead of another hand.
    public var tournamentResult: TournamentResult? {
        get { tournamentController.result }
        set { tournamentController.result = newValue }
    }

    public init(
        settings: TableSettings = .init(), seed: UInt64 = UInt64.random(in: .min ... .max),
        actionPause: TimeInterval = Timing.opponentPause, boardPause: TimeInterval = Timing.boardPause,
        clock: SessionClock = .continuous, initialStacks: [Int]? = nil, initialButton: Int = 0,
        inputGuard: TimeInterval? = nil, historyStore: HistoryStore? = nil,
        soundPlayer: any SoundPlaying = SilentSoundPlayer(), endgame: (any EndgameEngine)? = nil
    ) throws {
        guard settings.isValid else { throw TableError.invalidPlayers }
        if let initialStacks, initialStacks.count != TableRules.trainerSeats { throw TableError.invalidPlayers }
        self.settings = settings
        coachLevel = settings.coach
        isMuted = !settings.sounds
        sounds = SessionSounds(enabled: settings.sounds, player: soundPlayer)
        self.historyStore = historyStore
        if let historyStore {
            proMemory.playerRead = historyStore.playerRead(isTournament: settings.game == .tournament)
        }
        self.endgame = endgame
        self.generator = SeededGenerator(seed: seed)
        self.clock = clock
        let paceScale = settings.fastPace ? 0.35 : 1.0
        self.actionPause = actionPause * paceScale
        self.boardPause = boardPause * paceScale
        // The guard belongs to paced, on-screen play; unpaced sessions (tests, simulations) act at once.
        self.inputGuard = inputGuard ?? (actionPause > 0 ? Timing.inputGuard : 0)
        let players = (0..<TableRules.trainerSeats).map { index in
            TablePlayer(
                id: String(index),
                displayName: index == TableSettings.humanSeat
                    ? "You" : settings.opponents.first { $0.id == index }!.name,
                stack: initialStacks?[index] ?? settings.startingStack)
        }
        // A tournament starts at its first level and puts busted seats out; a cash game refills them.
        let blinds =
            settings.game == .tournament
            ? TournamentRules.levels[0] : BlindLevel(small: TableSettings.smallBlind, big: TableSettings.bigBlind)
        engine = try TableEngine(
            players: players,
            configuration: .init(
                smallBlind: blinds.small, bigBlind: blinds.big, startingStack: settings.startingStack),
            initialButton: initialButton, bustedSeats: settings.game == .tournament ? .out : .refill)
        snapshot = engine.snapshot(for: TableSettings.humanSeat)
        refresh()
    }
    /// Resumes an already-scripted engine decision for deterministic integration checks and renders.
    /// The same live decision pipeline computes the readout and the eventual coach grade.
    convenience init(
        settings: TableSettings, scriptedEngine: TableEngine, wager: PolicyObservation? = nil,
        preflop: [Int: PolicyObservation] = [:], seed: UInt64, endgame: (any EndgameEngine)? = nil,
        clock: SessionClock = .continuous, actionPause: TimeInterval = 0
    ) throws {
        try self.init(
            settings: settings, seed: seed, actionPause: actionPause, boardPause: 0, clock: clock, endgame: endgame)
        engine = scriptedEngine
        lastWager = wager
        preflopObservations = preflop
        refresh()
        mostRecentStartingHand = seats[TableSettings.humanSeat].cards
        handStartingStack = seats[TableSettings.humanSeat].stack
        if engine.actingSeat == TableSettings.humanSeat { beginHumanDecision() }
    }
}
