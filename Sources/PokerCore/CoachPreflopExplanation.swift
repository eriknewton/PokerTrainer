import Foundation

extension CoachExplanation {
    private static let middlePair = Rank.seven
    private static let broadway = Rank.ten
    private static let maximumExamples = 3
    private static let openingSeats: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind]
    private static func order(_ seat: Int, _ context: PolicyContext) -> Int {
        let distance = (seat - context.button + context.seats.count) % context.seats.count
        return distance == 0 ? context.seats.count : distance
    }
    private static func positionSentence(_ spot: CoachSpot) -> String {
        let context = spot.context
        // Out seats carry placeholder positions, so only seats still playing can be the big blind.
        let bigBlind = context.seats.firstIndex { $0.position == .bigBlind && !$0.isOut } ?? context.button
        func preflopOrder(_ seat: Int) -> Int {
            let distance = (seat - bigBlind + context.seats.count) % context.seats.count
            return distance == 0 ? context.seats.count : distance
        }
        let remaining = context.seats.indices.filter {
            $0 != context.seat && !context.seats[$0].folded && !context.seats[$0].isAllIn
        }
        let after = remaining.filter { preflopOrder($0) > preflopOrder(context.seat) }.count
        let later = remaining.filter { order($0, context) > order(context.seat, context) }.count
        let position = context.seats[context.seat].position
        let start = position == .underTheGun ? "Under the gun" : "From " + seatPhrase(position)
        return
            "\(start), \(after) \(after == 1 ? "player still acts" : "players still act") after you\(later == 0 ? ", and you act last on every later round" : ", and after the flop you act before \(later) of them")."
    }
    private static func standardSentence(_ hand: HandClass) -> String {
        let seats = openingSeats.filter { StandardRanges.opening(for: $0)[hand] > 0 }
        if seats.isEmpty { return "\(capital(name(hand))) is a fold from every seat when you are first in." }
        if seats.count == openingSeats.count {
            return "\(capital(name(hand))) is a standard raise from every seat that can open the pot."
        }
        return "\(capital(name(hand))) is a standard first raise from \(joined(seats.map { seatPhrase($0) }))."
    }
    private static func changeSentence(_ hand: HandClass) -> String {
        let seats = openingSeats.filter { StandardRanges.opening(for: $0)[hand] > 0 }
        guard !seats.isEmpty else { return "Nothing. This hand is a fold from every seat when you are first in." }
        return "This hand becomes a standard first raise from \(joined(seats.map { seatPhrase($0) }))."
    }
    private static func trouble(_ hand: HandClass) -> Bool {
        hand.kind != .pair && hand.high >= .jack && hand.low < broadway
    }
    private static func character(_ hand: HandClass) -> String {
        let label = capital(name(hand))
        if hand.kind == .pair {
            if hand.high >= broadway { return "\(label) can already beat smaller pairs without needing to improve." }
            if hand.high >= middlePair {
                return "\(label) is a middle pair, so higher cards on the board can make later calls difficult."
            }
            return
                "\(label) is a small pair, so it often needs a third \(HandWording.rankName(hand.high)) to win a large pot."
        }
        if trouble(hand) {
            let better = Rank.allCases.reversed().filter { $0 < hand.high && $0 > hand.low }.prefix(maximumExamples)
                .map { "\(HandWording.rankName(hand.high)) \(HandWording.rankName($0))" }
            return
                "\(label) can make a pair of \(plural(hand.high)), but \(joined(better)) share your \(HandWording.rankName(hand.high)) and beat your \(HandWording.rankName(hand.low)) when neither hand improves."
        }
        if hand.low >= broadway {
            return "\(label) has two high cards that can make a strong pair with a strong second card."
        }
        if hand.kind == .suited && hand.high.rawValue - hand.low.rawValue == 1 {
            return "\(label) can make straights and flushes, but often misses the flop and benefits from acting last."
        }
        if hand.kind == .suited {
            return "\(label) can make a flush, but the gap between the cards makes a straight harder to build."
        }
        return "\(label) cannot use both cards for a flush, and its low or separated cards make strong pairs difficult."
    }

    static func preflop(_ spot: CoachSpot, played: PlayerAction, best: PlayerAction) -> Text {
        let context = spot.context
        guard let hand = try? HandClass(cards: context.holeCards) else {
            return Text(
                why: ["The starting cards are unavailable.", "Choose the legal play shown below."],
                rule: .earlySeatStrongHands)
        }
        if CoachGrader.isAllInOrFold(spot) { return allInOrFold(spot, hand: hand, played: played, best: best) }
        if spot.preflopRaiseCount > 0 {
            return facingPreflopRaise(spot, hand: hand, best: best)
        }
        if context.legalActions.canCheck {
            let reason =
                isWager(best)
                ? "These strong starting cards can charge weaker hands to see the flop."
                : "The big blind is already paid, so checking lets you see the flop without spending another chip."
            let rule: CoachRule = isWager(best) ? .premiumsRaiseAgain : .earlySeatStrongHands
            return Text(why: [HandWording.strength(hero: context.holeCards, board: []), reason], rule: rule)
        }
        let standard = StandardRanges.opening(for: context.seats[context.seat].position)[hand] > 0
        if played == .call && spot.limperCount == 0 {
            let change = standard ? nil : changeSentence(hand)
            return Text(
                why: [
                    positionSentence(spot),
                    "Just calling keeps the price low for the blinds and cannot win the pot immediately.",
                    standardSentence(hand),
                ],
                change: change, rule: .raiseOrFold)
        }
        if standard && isWager(best) {
            if played == .fold {
                let rule: CoachRule =
                    [.button, .cutoff].contains(context.seats[context.seat].position)
                    ? .positionIsPower : .earlySeatStrongHands
                return Text(
                    why: [
                        positionSentence(spot), standardSentence(hand),
                        "Folding hands this strong gives up the pots that pay for the blinds you post each round.",
                    ],
                    rule: rule)
            }
            let chips = amount(best) ?? context.bigBlind
            let target = Double(context.bigBlind) * (CoachThresholds.openingMultiple + Double(spot.limperCount))
            let size =
                Double(chips) == target
                ? "The standard raise is \(chips) chips: two and a half big blinds plus \(spot.limperCount * context.bigBlind) chips for \(spot.limperCount) prior callers."
                : "The legal raise shown here is \(chips) chips, limited by the chips and betting limits in this hand."
            return Text(
                why: [
                    standardSentence(hand), character(hand),
                    "Raising can win the blinds at once and makes weaker hands pay to continue.", size,
                ], rule: .raiseOrFold)
        }
        let reason =
            trouble(hand)
            ? "A second-best pair can win small pots but lose large ones when it keeps calling."
            : "Saving these chips leaves more to play with when the starting cards and seat work together."
        let rule: CoachRule = trouble(hand) ? .kickerTrouble : .earlySeatStrongHands
        return Text(
            why: [positionSentence(spot), character(hand), reason],
            change: changeSentence(hand), rule: rule)
    }

    /// A tournament short stack first in: why all in or fold, and why the play made fits or does not.
    private static func allInOrFold(
        _ spot: CoachSpot, hand: HandClass, played: PlayerAction, best: PlayerAction
    ) -> Text {
        let context = spot.context
        let stack = CoachGrader.bigBlindsText(context.stackInBigBlinds)
        let allIn = context.seats[context.seat].stack + context.seats[context.seat].streetBet
        var why: [String] = []
        if played == .call {
            why.append(
                "With \(stack), just calling leaves you short and lets the players behind in cheaply; go all in or fold."
            )
        } else if let chips = amount(played), chips < allIn {
            why.append("With \(stack), a small raise commits your chips anyway; go all in or fold.")
        }
        why.append(
            isWager(best)
                ? "\(capital(name(hand))) is strong enough to go all in from here. Everyone else must risk their tournament to call."
                : "\(capital(name(hand))) is not strong enough to go all in from here, and the blinds will come round again."
        )
        why.append("Going all in wins the blinds often without a fight, and when called you still have a fair chance.")
        return Text(why: why, rule: .allInOrFold)
    }

    /// Raised pots explain the opponent's opening strength before the player's defending hand.
    private static func facingPreflopRaise(_ spot: CoachSpot, hand: HandClass, best: PlayerAction) -> Text {
        let context = spot.context
        let opener =
            spot.firstPreflopRaiser.flatMap { seat in spot.opponents.first { $0.seat == seat } }
            ?? spot.relevantOpponent
        let seat = opener?.position ?? .underTheGun
        let first =
            "\(opener?.name ?? "The other player") raised from \(seatPhrase(seat)), where the standard raising hands \([Position.underTheGun, .hijack].contains(seat) ? "are especially strong" : "include more hands than in an early seat")."
        let raising = StandardRanges.opening(for: seat)
        let better = HandClass.allCases.filter {
            $0.kind == hand.kind && raising[$0] > 0 && $0 != hand
                && (($0.high == hand.high && $0.low > hand.low) || ($0.low == hand.low && $0.high > hand.high)
                    || ($0.low == hand.high))
        }.prefix(maximumExamples).map { "\(HandWording.rankName($0.high)) \(HandWording.rankName($0.low))" }
        let premium = hand.kind == .pair && hand.high >= .queen || hand.high == .ace && hand.low == .king
        let price = priceSentence(spot)
        let mine = context.seats[context.seat]
        let paid = mine.streetBet
        let inBlind = mine.position == .bigBlind || mine.position == .smallBlind
        // The reasons must point the same way as the verdict: a hand the standard play continues
        // with is explained by why it continues, with its weakness as the closing caution.
        if premium {
            return Text(
                why: [
                    first,
                    "\(capital(name(hand))) is one of the strongest starting hands and can make weaker hands pay by raising again.",
                    price,
                ],
                rule: .premiumsRaiseAgain)
        }
        if best != .fold {
            return continuingPreflop(
                spot, hand: hand, best: best, first: first, price: price,
                mine: mine, paid: paid, inBlind: inBlind, better: better)
        }
        let second =
            better.isEmpty
            ? character(hand)
            : "\(capital(name(hand))) shares a card with stronger raising hands such as \(joined(better)); their other card is higher."
        return Text(why: [first, second, price], rule: .callingARaise)
    }

    /// Continuing advice leads with why the hand plays and leaves its weakness as a caution.
    private static func continuingPreflop(
        _ spot: CoachSpot, hand: HandClass, best: PlayerAction, first: String, price: String,
        mine: PolicySeat, paid: Int, inBlind: Bool, better: [String]
    ) -> Text {
        let context = spot.context
        var why = [
            first,
            "\(capital(name(hand))) is among the standard hands to \(isWager(best) ? "raise again" : "call") with from \(seatPhrase(mine.position)) against that raise.",
        ]
        if inBlind && paid > 0 {
            why.append(
                "You already have \(paid) \(paid == 1 ? "chip" : "chips") in, so you pay only \(context.legalActions.callAmount ?? 0) more. "
                    + price)
        } else {
            why.append(price)
        }
        if !better.isEmpty {
            why.append(
                "It is often behind hands such as \(joined(better)), so fold after the flop if you miss and face a bet."
            )
        }
        let late = mine.position == .button || mine.position == .cutoff
        let rule: CoachRule
        if inBlind && paid > 0 {
            rule = .blindDiscount
        } else if late {
            rule = .positionIsPower
        } else {
            rule = .callingARaise
        }
        return Text(why: why, rule: rule)
    }

    private static func seatPhrase(_ seat: Position) -> String {
        seat == .underTheGun ? "under the gun" : "the " + seat.rawValue.lowercased()
    }
    /// "a", "a and b", "a, b and c": lists read as a sentence, not as data.
    private static func joined(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }
}
