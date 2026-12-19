/// A pure value-type no-limit hold 'em table, driven by startHand, apply, and advance.
/// Seats never disappear. Under the cash-game rule busted opponents refill automatically and a busted
/// human must request a refill before the next deal; under the tournament rule a busted seat is out:
/// it gets no cards, posts no blinds, and the button and positions skip it.
/// Clockwise order is increasing seat index, wrapping at the end.
/// Histories record a fresh SplitMix64 deck seed obtained from the injected random source.
public struct TableEngine: Sendable {
    /// Validated table settings.
    public let configuration: TableConfiguration
    /// The human seat, which is never automatically refilled.
    public let humanSeat: Int
    /// Current named phase; complete also represents the initial idle table.
    public private(set) var state: HandState = .complete
    /// Current dealer seat. The first hand uses the initial button without rotating it.
    public private(set) var button: Int
    /// Number of hands started.
    public private(set) var handNumber = 0
    /// Public community cards in deal order.
    public private(set) var board: [Card] = []
    /// Seat required to act, or nil when the caller should advance the state machine.
    public private(set) var actingSeat: Int?
    /// Ordered privileged history for this hand, including its preceding top-ups.
    public private(set) var events: [HandEvent] = []
    /// Seed sufficient to reproduce this hand's shuffled deck on the same Swift runtime.
    public private(set) var deckSeed: UInt64?
    /// What happens to a seat that runs out of chips.
    public let bustedSeats: BustedSeatRule
    /// Blinds for the next hand dealt and the one in progress; they start at the configuration's and
    /// change only between hands, through `setBlinds`.
    public private(set) var smallBlind: Int
    public private(set) var bigBlind: Int
    /// Optional big-blind ante posted dead into the pot at the start of each hand (0 when disabled).
    public private(set) var bigBlindAnte: Int = 0

    var seats: [Seat]
    private var deck = Deck()
    var currentBet = 0
    var lastFullRaise = 0
    private var pending: Set<Int> = []
    private var pendingTopUps: [HandEvent] = []
    var settledPots: [Pot] = []
    var revealed: Set<Int> = []
    private var lastBigBlind: Int?

    /// Creates a table with 2–9 unique, nonempty player IDs and nonnegative stacks.
    /// Rejects invalid blind sizes, seat indices, and totals exceeding Int.max.
    public init(
        players: [TablePlayer], configuration: TableConfiguration,
        humanSeat: Int = 0, initialButton: Int = 0, bustedSeats: BustedSeatRule = .refill
    ) throws {
        guard configuration.smallBlind > 0, configuration.bigBlind >= configuration.smallBlind,
            configuration.startingStack >= configuration.bigBlind
        else { throw TableError.invalidConfiguration }
        guard (TableRules.minimumSeats...TableRules.maximumSeats).contains(players.count),
            players.allSatisfy({ !$0.id.isEmpty && $0.stack >= 0 }),
            Set(players.map(\.id)).count == players.count
        else { throw TableError.invalidPlayers }
        guard players.indices.contains(humanSeat), players.indices.contains(initialButton) else {
            throw TableError.invalidSeat
        }
        var total = 0
        for player in players {
            let sum = total.addingReportingOverflow(player.stack)
            guard !sum.overflow else { throw TableError.chipOverflow }
            total = sum.partialValue
        }
        self.configuration = configuration
        self.humanSeat = humanSeat
        self.button = initialButton
        self.bustedSeats = bustedSeats
        smallBlind = configuration.smallBlind
        bigBlind = configuration.bigBlind
        self.seats = players.map { Seat(player: $0, stack: $0.stack) }
    }

    /// Sets the blinds for the next hand, for a tournament's rising levels. Only between hands, so a
    /// hand is always played at the blinds it was dealt with.
    public mutating func setBlinds(small: Int, big: Int, ante: Int = 0) throws {
        guard state == .complete else { throw TableError.handInProgress }
        guard small > 0, big >= small, ante >= 0 else { throw TableError.invalidConfiguration }
        smallBlind = small
        bigBlind = big
        bigBlindAnte = ante
    }

    /// Restores the human to startingStack between hands, recording only the added chips.
    /// A player already at or above that balance receives nothing. Never removes chips.
    @discardableResult
    public mutating func topUpHuman() throws -> Int {
        guard state == .complete else { throw TableError.handInProgress }
        // A tournament has no buying back in: chips lost are gone for good.
        guard bustedSeats == .refill else { throw TableError.noTopUps }
        let amount = max(0, configuration.startingStack - seats[humanSeat].stack)
        try validateAdditionalChips(amount)
        if amount > 0 {
            seats[humanSeat].stack += amount
            let event = HandEvent.topUp(seat: humanSeat, amount: amount)
            pendingTopUps.append(event)
            events.append(event)
        }
        return amount
    }

    /// Starts a hand, drawing a replay seed from the injected random source.
    /// The seed drives a freshly shuffled Deck. Failed validation does not consume randomness.
    public mutating func startHand<R: RandomNumberGenerator>(using generator: inout R) throws {
        try validateStart()
        startValidated(seed: generator.next())
    }

    /// Replays a recorded seed directly, with the same initial stacks, button, and actions.
    public mutating func startHand(seed: UInt64) throws {
        try validateStart()
        startValidated(seed: seed)
    }

    /// Applies one decision from the explicitly identified actor. Invalid actions, amounts,
    /// or seat indices throw before any mutation, including to the history.
    public mutating func apply(_ action: PlayerAction, by seat: Int) throws {
        guard seats.indices.contains(seat) else { throw TableError.invalidSeat }
        guard actingSeat == seat else { throw TableError.notPlayersTurn }
        guard legalActions?.contains(action) == true else { throw TableError.illegalAction }
        let oldBet = currentBet
        var paid = 0
        switch action {
        case .fold:
            seats[seat].folded = true
        case .check:
            break
        case .call:
            paid = min(currentBet - seats[seat].streetBet, seats[seat].stack)
        case .bet(let total), .raise(let total):
            paid = total - seats[seat].streetBet
            currentBet = total
            let increment = total - oldBet
            if increment >= lastFullRaise { lastFullRaise = increment }
        }
        contribute(paid, seat: seat)
        seats[seat].lastActedBet = currentBet
        pending.remove(seat)
        if currentBet > oldBet {
            for other in seats.indices where other != seat && canAct(other) && seats[other].streetBet < currentBet {
                pending.insert(other)
            }
        }
        events.append(
            .action(
                seat: seat, street: state, action: action,
                paid: paid, streetTotal: seats[seat].streetBet))
        // Any betting state -> complete: a fold leaves one player; no cards are exposed.
        if liveSeats.count == 1 {
            returnUncalledBet()
            let winner = liveSeats[0]
            settledPots = makePots()
            for pot in settledPots { award(pot: pot, seat: winner, amount: pot.amount) }
            finishHand()
        } else {
            selectActor(after: seat)
        }
    }

    /// Advances exactly one named state when no decision remains:
    /// preflop -> flop -> turn -> river -> showdown -> complete.
    /// All-in runouts use the same steps, allowing the UI to animate each street.
    /// Showdown hands are exposed upon entering showdown; awards happen on its next advance.
    public mutating func advance() throws {
        guard handNumber > 0 else { throw TableError.handNotStarted }
        guard actingSeat == nil else { throw TableError.actionRequired }
        guard state != .complete else { throw TableError.cannotAdvance }
        // Transactional even if an internal card/evaluation invariant were ever violated.
        var next = self
        try next.advanceValidated()
        self = next
    }

    private var liveSeats: [Int] { seats.indices.filter { !seats[$0].folded } }
    func canAct(_ index: Int) -> Bool { !seats[index].folded && seats[index].stack > 0 }
    func clockwise(after index: Int) -> [Int] {
        (1...seats.count).map { (index + $0) % seats.count }
    }
    /// Seats dealt into hands, clockwise from the seat after `index`; every seat under the cash rule.
    func inPlay(after index: Int) -> [Int] { clockwise(after: index).filter { !seats[$0].out } }

    private mutating func startValidated(seed: UInt64) {
        events = pendingTopUps
        pendingTopUps = []
        for index in seats.indices {
            if bustedSeats == .refill && index != humanSeat && seats[index].stack == 0 {
                seats[index].stack = configuration.startingStack
                events.append(.topUp(seat: index, amount: configuration.startingStack))
            }
            // Once out, out for good: no rule ever gives an out seat chips again.
            if bustedSeats == .out && seats[index].stack == 0 { seats[index].out = true }
            seats[index].hole = []
            // An out seat is folded before the deal, so every betting and pot rule already passes over it.
            seats[index].folded = seats[index].out
            seats[index].contribution = 0
            seats[index].streetBet = 0
            seats[index].lastActedBet = nil
        }
        // Advance the button from the previous big blind (TDA dead-button rule) so no seat posts
        // the big blind twice in a row or skips blinds when seats bust out.
        if handNumber > 0, let previousBig = lastBigBlind {
            let nextBig = inPlay(after: previousBig)[0]
            let ring = inPlay(after: nextBig)
            button = ring.count == TableRules.minimumSeats ? ring[0] : ring[ring.count - 3]
        } else if handNumber > 0 || seats[button].out {
            button = inPlay(after: button)[0]
        }
        handNumber += 1
        deckSeed = seed
        deck = Deck()
        var generator = SeededGenerator(seed: seed)
        deck.shuffle(using: &generator)
        board = []
        revealed = []
        settledPots = []
        state = .preflop
        // A big blind posted short (all in for less) still sets the price everyone else must call.
        currentBet = bigBlind
        lastFullRaise = bigBlind
        events.append(.handStarted(number: handNumber, button: button, deckSeed: seed))
        // inPlay ends with the button itself. Heads-up the button posts the small blind.
        let playing = inPlay(after: button)
        let small = playing.count == TableRules.minimumSeats ? button : playing[0]
        let big = playing.count == TableRules.minimumSeats ? playing[0] : playing[1]
        postBlind(seat: small, position: .smallBlind, amount: smallBlind)
        postBlind(seat: big, position: .bigBlind, amount: bigBlind)
        if bigBlindAnte > 0, seats[big].stack > 0 {
            let paid = min(bigBlindAnte, seats[big].stack)
            seats[big].stack -= paid
            seats[big].contribution += paid
            events.append(.blindPosted(seat: big, position: .bigBlind, amount: paid))
        }
        lastBigBlind = big
        // Deal one card per seat per pass, starting left of the button.
        for _ in 0..<PokerRules.holeCards {
            for index in playing { seats[index].hole.append(deck.deal()!) }
        }
        for index in playing {
            events.append(.holeCardsDealt(seat: index, cards: seats[index].hole))
        }
        pending = Set(seats.indices.filter { canAct($0) })
        selectActor(after: big)
    }

    private mutating func contribute(_ amount: Int, seat: Int) {
        seats[seat].stack -= amount
        seats[seat].streetBet += amount
        seats[seat].contribution += amount
    }

    private mutating func postBlind(seat: Int, position: Position, amount: Int) {
        let paid = min(amount, seats[seat].stack)
        contribute(paid, seat: seat)
        events.append(.blindPosted(seat: seat, position: position, amount: paid))
    }

    private mutating func selectActor(after index: Int) {
        pending = pending.filter { canAct($0) }
        let actionable = seats.indices.filter { canAct($0) }
        // With no opponent able to bet, only an outstanding call/fold decision remains.
        if actionable.count == 1, let only = actionable.first {
            currentBet = min(currentBet, seats.map(\.streetBet).max() ?? 0)
            if seats[only].streetBet >= currentBet { pending.remove(only) }
        }
        actingSeat = clockwise(after: index).first { pending.contains($0) }
    }

    private mutating func advanceValidated() throws {
        returnUncalledBet()
        switch state {
        case .preflop:
            dealStreet(.flop, count: PokerRules.flopBoardCards)
        case .flop:
            dealStreet(.turn, count: PokerRules.turnBoardCards - PokerRules.flopBoardCards)
        case .turn:
            dealStreet(.river, count: PokerRules.riverBoardCards - PokerRules.turnBoardCards)
        case .river:
            state = .showdown
            for index in liveSeats {
                let evaluated = try HandEvaluator.evaluateWithCards(seats[index].hole + board)
                revealed.insert(index)
                events.append(.showdownHand(seat: index, cards: seats[index].hole, bestFive: evaluated.cards))
            }
        case .showdown:
            var values: [Int: HandValue] = [:]
            for index in liveSeats { values[index] = try HandEvaluator.evaluate(seats[index].hole + board) }
            settledPots = makePots()
            for pot in settledPots {
                let best = pot.eligibleSeats.compactMap { values[$0] }.max()
                let winners = clockwise(after: button).filter {
                    pot.eligibleSeats.contains($0) && values[$0] == best
                }
                let share = pot.amount / winners.count
                let oddChips = pot.amount % winners.count
                for (offset, winner) in winners.enumerated() {
                    award(pot: pot, seat: winner, amount: share + (offset < oddChips ? 1 : 0))
                }
            }
            finishHand()
        case .complete:
            throw TableError.cannotAdvance
        }
    }

    private mutating func dealStreet(_ street: HandState, count: Int) {
        // A new deck and the maximum seat limit guarantee all draws exist.
        _ = deck.deal(TableRules.burnCards)
        let cards = deck.deal(count)!
        board += cards
        state = street
        currentBet = 0
        lastFullRaise = bigBlind
        for index in seats.indices {
            seats[index].streetBet = 0
            seats[index].lastActedBet = nil
        }
        events.append(.streetDealt(street: street, cards: cards))
        pending = Set(seats.indices.filter { canAct($0) })
        selectActor(after: button)
    }

    private mutating func returnUncalledBet() {
        let ordered = seats.indices.sorted { seats[$0].contribution > seats[$1].contribution }
        let top = ordered[0]
        let excess = seats[top].contribution - seats[ordered[1]].contribution
        guard excess > 0 else { return }
        seats[top].contribution -= excess
        seats[top].streetBet -= excess
        seats[top].stack += excess
        events.append(.uncalledBetReturned(seat: top, amount: excess))
    }

    private mutating func award(pot: Pot, seat: Int, amount: Int) {
        seats[seat].stack += amount
        events.append(.potAwarded(pot: pot, seat: seat, amount: amount))
    }

    private mutating func finishHand() {
        for index in seats.indices {
            seats[index].contribution = 0
            seats[index].streetBet = 0
        }
        pending = []
        actingSeat = nil
        state = .complete
        events.append(.handCompleted)
    }
}
