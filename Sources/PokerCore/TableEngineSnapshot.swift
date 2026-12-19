extension TableEngine {
    /// Main and side pots, including current street contributions. While betting is open,
    /// the final layer may still contain an uncalled wager. After completion these are awarded pots.
    public var pots: [Pot] { state == .complete ? settledPots : makePots() }

    /// Exact legal options for the current actor, or nil outside an active decision.
    public var legalActions: LegalActions? {
        guard let actor = actingSeat else { return nil }
        let seat = seats[actor]
        let owed = max(0, currentBet - seat.streetBet)
        let maximum = seat.streetBet + seat.stack
        let hasOpponentWithChips = seats.indices.contains { $0 != actor && canAct($0) }
        let reopened =
            seat.lastActedBet.map {
                currentBet - $0 >= lastFullRaise
            } ?? true
        var betRange: ClosedRange<Int>?
        var raiseRange: ClosedRange<Int>?
        if hasOpponentWithChips && reopened && maximum > currentBet {
            if currentBet == 0 {
                betRange = min(bigBlind, maximum)...maximum
            } else {
                // Overflow means no full raise is affordable; only an all-in can be legal.
                let sum = currentBet.addingReportingOverflow(lastFullRaise)
                let minimum = sum.overflow ? maximum : min(sum.partialValue, maximum)
                raiseRange = minimum...maximum
            }
        }
        let callAmount = owed > 0 ? min(owed, seat.stack) : nil
        return LegalActions(
            canFold: true, canCheck: owed == 0,
            callAmount: callAmount,
            betRange: betRange, raiseRange: raiseRange)
    }

    /// Filters private cards for a seat, or for a spectator when viewerSeat is nil/invalid.
    /// Only nonfolded showdown hands become public, and remain visible after completion.
    public func snapshot(for viewerSeat: Int? = nil) -> TableSnapshot {
        let fullTable = Position.ordered(count: seats.count)
        // Positions are counted among the seats dealt in, so a short tournament table has a button,
        // blinds and cutoff like any table of that size. The ring ends with the button itself.
        let playing = [button] + inPlay(after: button).dropLast()
        let positions = Position.ordered(count: playing.count)
        return TableSnapshot(
            state: state,
            seats: seats.indices.map { index in
                let seat = seats[index]
                let holeCards = index == viewerSeat || revealed.contains(index) ? seat.hole : []
                // An out seat keeps its full-table position only as a placeholder; consumers skip out seats.
                let position =
                    playing.firstIndex(of: index).map { positions[$0] }
                    ?? fullTable[(index - button + seats.count) % seats.count]
                return SeatSnapshot(
                    playerID: seat.player.id, displayName: seat.player.displayName,
                    stack: seat.stack, position: position,
                    folded: seat.folded,
                    isAllIn: handNumber > 0 && !seat.folded && seat.stack == 0,
                    streetBet: seat.streetBet,
                    totalContribution: seat.contribution,
                    holeCards: holeCards, isOut: isOut(index))
            }, button: button, board: board,
            potTotal: seats.reduce(0) { $0 + $1.contribution }, actingSeat: actingSeat)
    }

    func makePots() -> [Pot] {
        let levels = Set(seats.map(\.contribution).filter { $0 > 0 }).sorted()
        var previous = 0
        var result: [Pot] = []
        for level in levels {
            let contributors = seats.indices.filter { seats[$0].contribution >= level }
            let amount = (level - previous) * contributors.count
            let eligible = contributors.filter { !seats[$0].folded }
            if let last = result.last, last.eligibleSeats == eligible {
                result[result.count - 1] = Pot(amount: last.amount + amount, eligibleSeats: eligible)
            } else {
                result.append(Pot(amount: amount, eligibleSeats: eligible))
            }
            previous = level
        }
        return result
    }
}
