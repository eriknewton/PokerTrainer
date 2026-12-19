extension TableEngine {
    struct Seat: Sendable {
        let player: TablePlayer
        var stack: Int
        var hole: [Card] = []
        var folded = false
        var contribution = 0
        var streetBet = 0
        // The bet level faced when last acting, used for cumulative short-all-in reopening.
        var lastActedBet: Int?
        /// Out of a tournament: set at the first deal after the seat's chips reach zero, never cleared.
        var out = false
    }

    /// Whether a seat is out of the tournament: it was not dealt in, or it lost its last chip in the
    /// hand just finished. Always false under the cash-game rule.
    func isOut(_ index: Int) -> Bool {
        seats[index].out || (bustedSeats == .out && state == .complete && handNumber > 0 && seats[index].stack == 0)
    }

    func validateAdditionalChips(_ amount: Int) throws {
        let total = seats.reduce(0) { $0 + $1.stack }
        guard !total.addingReportingOverflow(amount).overflow else { throw TableError.chipOverflow }
    }

    func validateStart() throws {
        guard state == .complete else { throw TableError.handInProgress }
        if bustedSeats == .out {
            guard seats[humanSeat].stack > 0, seats.filter({ $0.stack > 0 }).count >= TableRules.minimumSeats else {
                throw TableError.notEnoughPlayers
            }
        } else {
            guard seats[humanSeat].stack > 0 else { throw TableError.humanNeedsTopUp }
        }
        guard handNumber < Int.max else { throw TableError.chipOverflow }
        var total = seats.reduce(0) { $0 + $1.stack }
        for index in seats.indices where bustedSeats == .refill && index != humanSeat && seats[index].stack == 0 {
            let sum = total.addingReportingOverflow(configuration.startingStack)
            guard !sum.overflow else { throw TableError.chipOverflow }
            total = sum.partialValue
        }
    }
}
