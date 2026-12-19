extension CoachGrader {
    static func baseline(_ spot: CoachSpot, _ options: [CoachOption], openingRange: HandRange?) -> Plan {
        let context = spot.context
        let legal = context.legalActions
        let position = context.seats[context.seat].position
        let passive = options.first { $0.action == (legal.canCheck ? .check : .fold) } ?? options[0]
        let call = options.first { $0.action == .call } ?? passive
        let price = (try? PotOdds.price(call: legal.callAmount ?? 0, pot: context.potAvailableToCall)) ?? 0
        let raise = preferredRaise(spot, options) ?? call
        let title = legal.canCheck ? "Check for free" : "Fold this starting hand"
        var plan = Plan(
            best: passive, title: title,
            reason: "Keep your chips when there is no clear reason to pay.",
            lesson: "Starting hands and position decide which pots are worth entering.")
        if context.board.isEmpty, let hand = try? HandClass(cards: context.holeCards) {
            // Set before any chart rule runs; the chance-based plan returned below never carries it.
            plan.usesStartingHands = true
            if isAllInOrFold(spot) {
                planAllInOrFold(spot, hand: hand, options: options, passive: passive, plan: &plan)
                return plan
            }
            if isShortStackFacingRaise(spot) {
                planShortStackFacingRaise(spot, hand: hand, options: options, passive: passive, plan: &plan)
                return plan
            }
            // Facing a tournament all-in the chart of standard calls does not fit: compare chance with price.
            if context.tournament, facesAllIn(spot) {
                return chancePlan(spot, options, passive: passive, call: call, raise: raise, price: price)
            }
            let opening = (openingRange ?? StandardRanges.opening(for: position))[hand]
            let opener = spot.firstPreflopRaiser.map { context.seats[$0].position } ?? .underTheGun
            if spot.preflopRaiseCount == 0 {
                planUnraised(
                    spot, hand: hand, opening: opening, passive: passive,
                    call: call, raise: raise, price: price, plan: &plan)
            } else if spot.preflopRaiseCount == 1 {
                planFacingRaise(
                    spot, hand: hand, opener: opener, passive: passive,
                    call: call, raise: raise, price: price, plan: &plan)
            } else if hand.kind == .pair && hand.high >= CoachThresholds.repeatedRaisePair {
                plan.best = raise
                plan.acceptable = [call]
                plan.title = "Continue with a top starting hand"
                plan.wagerCeiling = context.legalActions.raiseRange?.upperBound
                plan.reason = "Repeated raises require your strongest starting hands; this high pair belongs there."
            } else if foldsToOneRaise(spot, hand: hand, opener: opener) {
                plan.title = "Fold to two raises"
                plan.reason =
                    "This starting hand is not among the standard hands to continue with against one raise from the \(opener.rawValue.lowercased()) seat, and here a second player has raised again. A hand that folds to one raise folds to two."
            } else {
                return chancePlan(spot, options, passive: passive, call: call, raise: raise, price: price)
            }
            return plan
        }
        return chancePlan(spot, options, passive: passive, call: call, raise: raise, price: price)
    }

    /// Whether standard play would already have folded this hand to the first raise. A second
    /// raise does not rescue such a hand, whatever the price: the chance to win is measured against
    /// one player and leaves out the bets still to come. Asked only while the player has put in no
    /// more than a blind; after raising, or calling a raise, the hand has already passed a chart.
    private static func foldsToOneRaise(_ spot: CoachSpot, hand: HandClass, opener: Position) -> Bool {
        let context = spot.context
        let mine = context.seats[context.seat]
        guard mine.streetBet <= context.bigBlind else { return false }
        return StandardRanges.reraising(against: opener)[hand] == 0
            && StandardRanges.calling(from: mine.position, against: opener)[hand] == 0
    }

    /// An unopened pot uses the position chart, with a cheap-call allowance for the blinds.
    private static func planUnraised(
        _ spot: CoachSpot, hand: HandClass, opening: Double, passive: CoachOption,
        call: CoachOption, raise: CoachOption, price: Double, plan: inout Plan
    ) {
        let context = spot.context
        let legal = context.legalActions
        let position = context.seats[context.seat].position
        if legal.canCheck {
            plan.reason = "In the big blind, checking is free. Keep the chance to improve without paying more."
            if Self.bigBlindIsolationRange.contains(hand) {
                plan.best = raise
                plan.acceptable = [passive]
                plan.wagerCeiling = potRaise(spot)
                plan.title = "Raise your strong hand"
                plan.reason =
                    "Checking is free, but this is a strong starting hand. Raise so weaker hands pay to see the flop."
            }
        } else if opening > 0 {
            plan.best = raise
            plan.title =
                spot.limperCount > 0
                ? "Raise larger because players have called"
                : "Raise from the \(position.rawValue.lowercased()) seat"
            plan.wagerCeiling = potRaise(spot)
            plan.reason = "This starting hand belongs in the standard raising hands for your position."
            if spot.limperCount > 0 {
                plan.reason += " Add a big blind for each caller so they pay more to continue."
            }
            if opening < CoachThresholds.raiseCutoff {
                plan.acceptable.append(passive)
                plan.reason += " It is a sometimes hand: raising or folding is fine."
            }
        } else if spot.limperCount > 0, [.smallBlind, .bigBlind].contains(position),
            price <= CoachThresholds.cheapPrice,
            StandardRanges.limped[hand] > 0
        {
            plan.best = call
            plan.title = "Call cheaply from the blinds"
            plan.reason =
                "You have already paid part of the blind, and this hand is among the standard hands for an unraised pot. The price to call is small."
        } else {
            plan.reason =
                "This starting hand is not in the standard raising hands for the \(position.rawValue.lowercased()) seat. Save chips for stronger starting hands."
        }
    }

    /// A first raise switches from opening hands to the caller's and raiser's defense charts,
    /// tightening calls when facing an oversized open (> 4 BB).
    private static func planFacingRaise(
        _ spot: CoachSpot, hand: HandClass, opener: Position, passive: CoachOption,
        call: CoachOption, raise: CoachOption, price: Double, plan: inout Plan
    ) {
        let context = spot.context
        let position = context.seats[context.seat].position
        let highest = context.seats.map(\.streetBet).max() ?? context.bigBlind
        let openBigBlinds = Double(highest) / Double(max(1, context.bigBlind))
        let weight = StandardRanges.reraising(against: opener)[hand]
        if weight > 0 {
            plan.best = raise
            plan.title = "Raise again with this starting hand"
            plan.wagerCeiling = potRaise(spot)
            plan.reason =
                "This hand is among the standard raising hands against a first raise from the \(opener.rawValue.lowercased()) seat."
            plan.acceptable.append(call)
            if weight < CoachThresholds.raiseCutoff {
                plan.acceptable.append(passive)
                plan.reason += " It is a sometimes raise; folding is fine too."
            }
        } else if openBigBlinds > 4.0 {
            if Self.oversizedOpenCallRange.contains(hand) {
                plan.best = call
                plan.title = "Call the large raise with a strong hand"
                plan.reason =
                    "This raise is larger than standard, so fold marginal hands and continue only with strong pairs and high cards."
            } else {
                plan.reason =
                    "The raise is unusually large for this starting hand; tighten up against oversized raises."
            }
        } else if StandardRanges.calling(from: position, against: opener)[hand] > 0 {
            plan.best = call
            plan.title = "Call with a standard defending hand"
            plan.reason =
                "This hand is among the standard calling hands from the \(position.rawValue.lowercased()) seat against the \(opener.rawValue.lowercased()) seat."
            if position == .bigBlind && spot.closingAction && price <= CoachThresholds.cheapPrice {
                plan.reason += " In the big blind you close the action with a good price to call."
            }
        } else {
            plan.reason =
                "This starting hand is not among the standard calling or raising hands against a raise from the \(opener.rawValue.lowercased()) seat."
        }
    }

    private static let oversizedOpenCallRange: Set<HandClass> = Set(
        ["JJ", "TT", "99", "88", "77", "AQs", "AJs", "AQo", "KQs"].compactMap(HandClass.init))

    /// Strong linear hands the big blind should raise for value over limpers.
    private static let bigBlindIsolationRange: Set<HandClass> = Set(
        ["AA", "KK", "QQ", "JJ", "TT", "99", "88", "AKs", "AQs", "AJs", "ATs", "AKo", "AQo", "AJo", "KQs"]
            .compactMap(HandClass.init))
}
