/// The habit of yours a pro is pressing at this decision: you face a bet or raise from a pro, and the
/// read on you shows you fold to exactly this kind of bet far more, or far less, than a solid regular.
/// It names your own habit only, from your own actions; it never hints at what the pro is holding.
public struct PressedHabit: Sendable, Equatable {
    public let rate: PlayerRead.Rate
    /// A solid regular's fold share for the same spot.
    public let typical: Double
    /// True when you fold too often here; false when you fold too rarely.
    public let foldsTooOften: Bool
    /// "river bets": short, for the one-line note at the table.
    let short: String
    /// "bets on the river": for the coach's explanation.
    let long: String

    /// "They know you fold to 14 of 18 river bets", short enough for the coach notes line.
    public var note: String {
        "They know you fold to \(foldsTooOften ? "" : "only ")\(rate.hits) of \(rate.chances) \(short)"
    }

    /// What the pros do about it, for the coach's reason. `withChance` adds that the chance to win
    /// already counts it, said only when the coach has worked that chance out.
    public func explanation(withChance: Bool) -> String {
        let typicalPercent = Int((typical * 100).rounded())
        var text =
            "Over your hands so far you have folded to \(foldsTooOften ? "" : "only ")\(rate.hits) of \(rate.chances) \(long), where a solid regular folds about \(typicalPercent)% of the time."
        text +=
            foldsTooOften
            ? " The pros know it, and this is the spot they aim at: against you they bet here with many hands that would otherwise give up."
            : " The pros know it: here they bet more medium hands they expect you to pay, and bluff you less."
        if withChance { text += " Your chance to win already counts that, so go by it, not by habit." }
        return text
    }
}

extension PlayerRead {
    /// The habit a pro is pressing in `spot`, or nil when you are not facing a pro's bet, the read has
    /// too few chances for this spot, or your rate is close to a typical player's.
    ///
    /// Each spot here is the same one `PlayerRead.add` records, so the count shown is the count of
    /// exactly this decision: must match the recording rules in `PlayerRead.swift`.
    public func pressedHabit(in spot: CoachSpot) -> PressedHabit? {
        let context = spot.context
        let me = context.seat
        guard context.legalActions.callAmount != nil, let bettor = spot.bettorSeat,
            let opponent = spot.opponents.first(where: { $0.seat == bettor }), opponent.personality.isPro
        else { return nil }
        let mineHere = context.actions(on: context.state).filter { $0.seat == me }
        let rate: Rate
        let typical: Double
        let short: String
        let long: String
        let minimum: Int
        if context.state == .preflop {
            let raisers = context.preflopRaisers
            minimum = PopulationHabits.minimumPreflopChances
            if raisers.contains(me), raisers.last != me, raisers.filter({ $0 == me }).count == 1 {
                (rate, typical) = (foldsToReraise, PopulationHabits.foldsToReraise)
                (short, long) = ("reraises", "reraises of your opening raise")
            } else if mineHere.isEmpty, raisers.count == 1, spot.limperCount == 0,
                [.smallBlind, .bigBlind].contains(context.seats[me].position),
                [.cutoff, .button, .smallBlind].contains(context.seats[raisers[0]].position)
            {
                (rate, typical) = (foldsBlindToSteal, PopulationHabits.foldsBlindToSteal)
                (short, long) = ("late raises on your blind", "late raises against your blind")
            } else {
                return nil
            }
        } else {
            minimum = PopulationHabits.minimumPostflopChances
            if mineHere.contains(where: \.isAggressive) {
                (rate, typical) = (foldsToRaise, PopulationHabits.foldsToRaise)
                (short, long) = ("raises of your bets", "raises of your bets")
            } else if mineHere.allSatisfy({ $0.action == .check }) {
                switch context.state {
                case .flop:
                    (rate, typical, short, long) = (
                        foldsToFlopBet, PopulationHabits.foldsToFlopBet, "flop bets", "bets on the flop"
                    )
                case .turn:
                    (rate, typical, short, long) = (
                        foldsToTurnBet, PopulationHabits.foldsToTurnBet, "turn bets", "bets on the turn"
                    )
                default:
                    (rate, typical, short, long) = (
                        foldsToRiverBet, PopulationHabits.foldsToRiverBet, "river bets", "bets on the river"
                    )
                }
            } else {
                // You already called once on this street: the read counts only the first answer.
                return nil
            }
        }
        guard let yours = rate.share(minimum: minimum) else { return nil }
        let margin = PopulationHabits.leanMargin
        let tooOften = yours > typical * (1 + margin)
        guard tooOften || yours < typical * (1 - margin) else { return nil }
        return PressedHabit(rate: rate, typical: typical, foldsTooOften: tooOften, short: short, long: long)
    }
}
