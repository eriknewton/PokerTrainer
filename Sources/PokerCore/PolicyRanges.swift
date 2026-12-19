extension RuleBasedPolicy {
    /// Nominal starting holdings used by this personality, before mistakes or betting pressure.
    /// Solid uses position charts; the big blind uses its defense range versus the button.
    /// Other personalities use the same ranked-hand cutoff as their preflop decisions.
    /// This is a stated coaching assumption, not an inference from an opponent's actual cards.
    public func playingRange(for position: Position) -> HandRange {
        if personality.parameters.usesStandardRanges {
            var base =
                position == .bigBlind
                ? StandardRanges.calling(from: position, against: .button) : StandardRanges.opening(for: position)
            if personality.isPro && [.cutoff, .button, .smallBlind].contains(position) {
                let width = ProTuning.chartShare(position) + proStyle.stealExtra
                for hand in HandClass.allCases where Self.startingPercentiles[hand, default: 1] < width {
                    if base[hand] == 0 { try! base.setWeight(1, for: hand) }
                }
            }
            return base
        }
        var range = HandRange()
        for hand in HandClass.allCases
        where Self.startingPercentiles[hand, default: 1] < personality.parameters.playedFraction {
            // A weight of 1 is finite and inside the accepted 0...1 interval.
            try! range.setWeight(1, for: hand)
        }
        return range
    }

    // Both actual preflop play and inference read these same charts and opener selection.
    func preflopCharts(in context: PolicyContext) -> (opening: HandRange, calling: HandRange, raising: HandRange) {
        let opener: Int?
        if let firstRaiser = context.preflopRaisers.first(where: { $0 != context.seat }) {
            opener = firstRaiser
        } else {
            let highest = context.seats.map(\.streetBet).max() ?? context.bigBlind
            opener = context.seats.indices.first { $0 != context.seat && context.seats[$0].streetBet == highest }
        }
        let position = opener.map { context.seats[$0].position } ?? .underTheGun
        return (
            StandardRanges.opening(for: context.seats[context.seat].position),
            StandardRanges.calling(from: context.seats[context.seat].position, against: position),
            StandardRanges.reraising(against: position)
        )
    }

    // Nominal candidates before action conditioning. A defender can hold calling or reraising
    // hands absent from its opening chart; inclusion frequency is applied once by policy queries.
    func preflopPlayingRange(in context: PolicyContext) -> HandRange {
        let position = context.seats[context.seat].position
        guard personality.parameters.usesStandardRanges,
            (context.seats.map(\.streetBet).max() ?? context.bigBlind) > context.bigBlind
        else {
            return playingRange(for: position)
        }
        let charts = preflopCharts(in: context)
        var range = HandRange()
        for hand in HandClass.allCases where charts.calling[hand] > 0 || charts.raising[hand] > 0 {
            // A weight of 1 is finite and inside the accepted 0...1 interval.
            try! range.setWeight(1, for: hand)
        }
        if personality.isPro {
            for hand in Self.lightReraiseHands.union(Self.fourBetBluffs).union(Self.threeBetCallsInPosition) {
                try! range.setWeight(1, for: hand)
            }
        }
        return range
    }

    /// Returns the range assumptions used after the flop, one per live opponent.
    /// Uses public preflop and current-street action history when available; falls back to
    /// cutoff/limped defaults when no line is present (preserving ReferencePolicy compatibility).
    public func opponentAssumptions(in context: PolicyContext) -> [EquityOpponent] {
        let preflopRaisers = context.preflopRaisers
        let threeBettor = preflopRaisers.count >= 2 ? preflopRaisers[1] : nil
        return context.seats.indices.filter { $0 != context.seat && !context.seats[$0].folded }.map { index in
            let isBettor = context.seats[index].streetBet > context.seats[context.seat].streetBet
            if !context.line.isEmpty, personality.isPro {
                if index == threeBettor {
                    return .range(StandardRanges.reraising(against: .button))
                }
                if preflopRaisers.contains(index) {
                    return .range(StandardRanges.opening(for: context.seats[index].position))
                }
                if isBettor {
                    return .range(StandardRanges.opening(for: .cutoff))
                }
                return .range(StandardRanges.calling(from: .bigBlind, against: .button))
            }
            let range = isBettor ? StandardRanges.opening(for: .cutoff) : StandardRanges.limped
            return .range(range)
        }
    }
}
