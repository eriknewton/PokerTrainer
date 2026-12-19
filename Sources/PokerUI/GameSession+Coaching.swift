import Foundation
import PokerCore

extension GameSession {
    public var hint: String {
        let seat = seats[TableSettings.humanSeat]
        let place =
            seat.position == .button
            ? "on the button, so you act last after the flop" : "in the \(seat.positionName.lowercased()) seat"
        var text = "You have \(holding). You are \(place)."
        let bigBlinds = Double(seat.stack + seat.currentBet) / Double(bigBlind)
        if isTournament, isUnopenedPreflop, bigBlinds <= ShortStackChart.allInOrFoldBigBlinds,
            let hand = try? HandClass(cards: seat.cards)
        {
            // The same chart the coach grades with, so the hint and the grade agree.
            let chartSeat = ShortStackChart.Seat(position: seat.position, playersLeft: playersLeft)
            let allIn = ShortStackChart.goesAllIn(hand, seat: chartSeat, bigBlinds: bigBlinds)
            return text
                + " With \(CoachGrader.bigBlindsText(bigBlinds)), go all in or fold: this hand is \(allIn ? "strong enough to go all in" : humanLegalActions?.canCheck == true ? "a check" : "a fold") from here."
        }
        if isUnopenedPreflop, seat.position != .bigBlind, let hand = try? HandClass(cards: seat.cards) {
            let frequency = StandardRanges.opening(for: seat.position)[hand]
            let play: String
            if frequency >= 1 {
                play = "raise"
            } else if frequency > 0 {
                play = "sometimes raise"
            } else {
                play = "fold"
            }
            text += " Nobody has entered the pot yet: standard ranges \(play) this hand from here."
        }
        return text
    }
    /// True before the flop while only the blinds are in: a starting-hand question, not a pot-odds one.
    private var isUnopenedPreflop: Bool {
        board.isEmpty
            && seats.filter {
                $0.id != TableSettings.humanSeat && !$0.folded && $0.currentBet >= bigBlind
            }.count <= 1
            && (seats.map(\.currentBet).max() ?? 0) <= bigBlind
    }
    private var holding: String {
        let cards = seats[TableSettings.humanSeat].cards
        if let value = try? HandEvaluator.evaluate(cards + board) { return Self.shortDescription(value) }
        guard let hand = try? HandClass(cards: cards) else { return "no cards yet" }
        if hand.kind == .pair { return "a pair of \(hand.high.spokenPlural)" }
        return
            "\(hand.high.spokenName.lowercased()) and \(hand.low.spokenName.lowercased()) of \(hand.kind == .suited ? "the same suit" : "different suits")"
    }
    /// Stops the coach popping up for the rest of this table. It keeps watching and grading, so the
    /// Coach button, the hand review and the chat coach all still have its advice.
    public func quietCoach() {
        coachLevel = .off
    }

    /// Whether the coach's panels show at this decision: always unless the coach is on request, then
    /// only after you tap Coach.
    public var coachVisible: Bool { coachLevel != .off || coachRevealed }

    /// On request: shows the coach's panel for this decision. False when there is nothing to show yet.
    @discardableResult public func revealCoach() -> Bool {
        guard isHumanTurn, decisionSpot != nil else { return false }
        coachRevealed = true
        return true
    }

    /// On request: opens the coach's review of the hand just finished.
    public func openHandReview() {
        guard isComplete, !handReview.isEmpty else { return }
        reviewPresented = true
    }
    func prepareCoaching(token: Int) {
        // The coach watches every decision, whatever the setting: the setting only decides what pops up.
        guard let context = try? engine.policyContext() else { return }
        let opponents = settings.opponents
        let profiles = opponents.filter { !context.seats[$0.id].folded }.map {
            CoachOpponent(
                seat: $0.id, name: $0.name, personality: $0.personality, position: context.seats[$0.id].position)
        }
        var raises: [Int] = []
        var limpers = Set<Int>()
        var lastAggressor: Int?
        var streetBettor: Int?
        for event in engine.events {
            guard case .action(let seat, let street, let action, _, _) = event else { continue }
            switch action {
            case .bet, .raise:
                if seat != TableSettings.humanSeat { lastAggressor = seat }
                if street == context.state { streetBettor = seat }
                if street == .preflop { raises.append(seat) }
            case .call:
                if street == .preflop && raises.isEmpty { limpers.insert(seat) }
            default: break
            }
        }
        let highest = context.seats.map(\.streetBet).max() ?? 0
        let closing = context.seats.enumerated().allSatisfy { index, seat in
            index == context.seat || seat.folded || seat.isAllIn || seat.streetBet == highest
        }
        decisionSpot = CoachSpot(
            context: context, chanceToWin: nil, estimatedOpponentCount: 0, assumption: "",
            opponents: profiles, bettorSeat: context.legalActions.callAmount != nil ? streetBettor : nil,
            lastAggressorSeat: lastAggressor, firstPreflopRaiser: raises.first,
            preflopRaiseCount: raises.count, limperCount: limpers.count, closingAction: closing,
            facedRaise: {
                if lastWager?.context.state == context.state, case .raise = lastWager?.action { return true }
                return false
            }())
        // The coach names a habit only when a pro is the bettor; `pressedHabit(in:)` checks that.
        decisionSpot?.read = playerRead
        guard !context.board.isEmpty || !raises.isEmpty else { return }
        startAdvice(context: context, opponents: opponents, streetBettor: streetBettor, token: token)
    }

    private func startAdvice(
        context: PolicyContext, opponents: [OpponentSettings], streetBettor: Int?, token: Int
    ) {
        let seed = generator.next()
        // Only this street's last opposing wager can explain a currently faced bet.
        let wager =
            context.legalActions.callAmount != nil && lastWager?.context.state == context.state
                && lastWager?.context.seat == streetBettor ? lastWager : nil
        let preflopEvidence = preflopObservations
        let wagerHands = wager == nil ? nil : lastWagerHands
        let bettorSeat = streetBettor
        let read = playerRead
        let images = Dictionary(uniqueKeysWithValues: opponents.compactMap { o in image(for: o.id).map { (o.id, $0) } })
        adviceTask = Task { [weak self] in
            let advice = await Task.detached(priority: .userInitiated) {
                Self.calculateAdvice(
                    context: context, opponents: opponents, bettorSeat: bettorSeat,
                    wager: wager, preflopEvidence: preflopEvidence, wagerHands: wagerHands, read: read, images: images,
                    seed: seed)
            }.value
            guard !Task.isCancelled, let self, self.decisionID == token, !self.stopped else { return }
            self.decisionSpot?.chanceToWin = advice?.equity
            self.decisionSpot?.estimatedOpponentCount = advice?.opponentCount ?? 0
            self.decisionSpot?.assumption = advice?.assumption ?? ""
            self.decisionSpot?.opponentHands = context.legalActions.callAmount == nil ? nil : advice?.opponentHands
            var shown = advice
            // The conclusion is taken from the spot the coach will grade, after it has the chance to
            // win, so the readout never recommends a play that is then graded costly.
            if let spot = self.decisionSpot, let guidance = CoachGrader.callGuidance(spot: spot) {
                shown?.verdict += " " + Self.callSentence(guidance)
            }
            self.advice = shown
        }
    }
    func makeReview(_ action: PlayerAction, timedOut: Bool = false) {
        guard var spot = decisionSpot else { return }
        // Guard against a fast-click race where postflop equity wasn't populated before grading.
        if spot.chanceToWin == nil, !spot.context.board.isEmpty {
            let opponents = settings.opponents
            let streetBettor = spot.bettorSeat
            let wager =
                spot.context.legalActions.callAmount != nil && lastWager?.context.state == spot.context.state
                    && lastWager?.context.seat == streetBettor ? lastWager : nil
            let images = Dictionary(
                uniqueKeysWithValues: opponents.compactMap { o in image(for: o.id).map { (o.id, $0) } })
            if let computed = Self.calculateAdvice(
                context: spot.context, opponents: opponents, bettorSeat: streetBettor,
                wager: wager, preflopEvidence: preflopObservations,
                wagerHands: wager == nil ? nil : lastWagerHands, read: playerRead, images: images,
                seed: generator.next())
            {
                spot.chanceToWin = computed.equity
                spot.estimatedOpponentCount = computed.opponentCount
                spot.assumption = computed.assumption
                spot.opponentHands = spot.context.legalActions.callAmount == nil ? nil : computed.opponentHands
                decisionSpot = spot
            }
        }
        spot.timedOut = timedOut || self.timedOut
        let grade = CoachGrader.grade(spot: spot, played: action)
        let currentID = decisionID
        let item = DecisionReview(
            id: currentID, spot: spot, grade: grade,
            context: reviewContext(spot))
        review = item
        handReview.append(item)
        // Evaluate Hero's heads-up turn/river decision asynchronously off the main actor when coaching is active.
        if coachLevel != .off, let native = endgame,
            spot.context.state == .turn || spot.context.state == .river,
            EndgameRound(
                context: spot.context, history: EndgameHistory(events: engine.events), street: spot.context.state)
                != nil
        {
            var policies = Dictionary(uniqueKeysWithValues: settings.opponents.map { ($0.id, policy(for: $0)) })
            policies[TableSettings.humanSeat] = RuleBasedPolicy(personality: .solid, skill: .strong)
            let snapshotPolicies = policies
            let preflop = preflopObservations
            let flop = flopObservations
            let history = EndgameHistory(events: engine.events)
            let spotContext = spot.context
            solverReviewTask = Task { [weak self] in
                let solverAdvice = await Task.detached(priority: .utility) {
                    EndgameDecision.evaluateHeroSpot(
                        engine: native, context: spotContext, played: action, policies: snapshotPolicies,
                        preflop: preflop, flop: flop, history: history)
                }.value
                guard let self, let solverAdvice, !self.stopped else { return }
                if let idx = self.handReview.firstIndex(where: { $0.id == currentID }) {
                    var updatedGrade = self.handReview[idx].grade
                    updatedGrade.solverAdvice = solverAdvice
                    let updated = DecisionReview(
                        id: self.handReview[idx].id, spot: self.handReview[idx].spot,
                        grade: updatedGrade, context: self.handReview[idx].context)
                    self.handReview[idx] = updated
                    if self.review?.id == currentID { self.review = updated }
                }
            }
        }
    }

    /// What the review sheet says happened before the decision: the bet faced, the pot and your seat.
    /// `now` words it for a preview of a play not yet made.
    func reviewContext(_ spot: CoachSpot, now: Bool = false) -> String {
        let opponentContext: String
        if let bettor = spot.opponents.first(where: { $0.seat == spot.bettorSeat }) {
            // Seat labels read "Bets 8" or "Raises to 24"; the review speaks in the past tense.
            let label = seats[bettor.seat].lastAction
            let past: String
            if label.hasPrefix("Bets ") {
                past = "bet " + label.dropFirst("Bets ".count)
            } else if label.hasPrefix("Raises to ") {
                past = "raised to " + label.dropFirst("Raises to ".count)
            } else {
                past = "bet or raised"
            }
            opponentContext = "\(bettor.name) \(past). "
        } else if let last = lastActingOpponent, seats[last].lastAction == "Checked" {
            opponentContext = "\(seats[last].name) checked to you. "
        } else {
            opponentContext = ""
        }
        return opponentContext
            + "The pot \(now ? "is" : "was") \(pot). You \(now ? "are" : "were") in the "
            + "\(seats[TableSettings.humanSeat].positionName.lowercased()) seat."
    }
}
