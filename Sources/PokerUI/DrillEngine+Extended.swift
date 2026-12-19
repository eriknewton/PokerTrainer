import Foundation
import PokerCore

/// Preflop spot trainer: first-in opens, facing a raise, big blind defense, and small blind 3-bet-or-fold.
struct PreflopQuestion: Equatable, Sendable {
    let hero: [Card]
    let position: Position
    let facingPosition: Position?
    let choices: [String]
    let acceptedIndices: Set<Int>
    let context: String
    let prompt: String
    let explanation: String
}

/// Short-stack tournament push/fold and call-shove trainer (5–12 big blinds, including bubble spots).
struct ShortStackQuestion: Equatable, Sendable {
    let hero: [Card]
    let position: Position
    let bigBlinds: Int
    let facingShoveFrom: Position?
    let isBubble: Bool
    let choices: [String]
    let acceptedIndices: Set<Int>
    let context: String
    let prompt: String
    let explanation: String
}

/// Flop betting & board texture trainer (dry vs wet boards, acting first vs last, stack-to-pot depth).
struct PostflopQuestion: Equatable, Sendable {
    let deal: DrillDeal
    let position: Position
    let actsLast: Bool
    let pot: Int
    let stack: Int
    let isWet: Bool
    let choices: [String]
    let acceptedIndices: Set<Int>
    let context: String
    let prompt: String
    let explanation: String
}

/// River decision trainer (uses the native endgame engine when available, with a local calculation fallback).
struct RiverQuestion: Equatable, Sendable {
    let deal: DrillDeal
    let opponent: OpponentSettings
    let position: Position
    let pot: Int
    let bet: Int
    let stack: Int
    let facingBet: Bool
    let choices: [String]
    let acceptedIndices: Set<Int>
    let chance: Double
    let usedEndgame: Bool
    let context: String
    let prompt: String
    let explanation: String
}

/// Replay-your-mistakes question built from Hero's recent costly hands (or a curated common mistake when none exist).
struct MistakeQuestion: Equatable, Sendable {
    let cards: [Card]
    let board: [Card]
    let position: Position
    let street: String
    let context: String
    let prompt: String
    let choices: [String]
    let acceptedIndices: Set<Int>
    let explanation: String
    let fromHistory: Bool
}

extension DrillEngine {
    func preflopQuestion() -> PreflopQuestion {
        var deck = Deck()
        deck.shuffle(using: &random)
        let hero = deck.deal(PokerRules.holeCards)!
        let handClass = try! HandClass(cards: hero)
        let facingRaise = Bool.random(using: &random)
        if !facingRaise {
            let openSeats: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind]
            let seat = openSeats.randomElement(using: &random)!
            let weight = StandardRanges.opening(for: seat)[handClass]
            let choices = ["Fold", "Raise"]
            let accepted: Set<Int> =
                weight >= 0.8 ? [1] : weight > 0 ? [0, 1] : [0]
            let context =
                "Six-seat table, 100 big blinds deep. Everyone folds to you in the \(seat.rawValue.lowercased())."
            let explanation: String
            if weight >= 0.8 {
                explanation =
                    "\(handClass.description) is strong enough to raise first in from the \(seat.rawValue.lowercased()). Raising puts pressure on the blinds instead of letting everyone see a cheap flop."
            } else if weight > 0 {
                explanation =
                    "\(handClass.description) is right on the edge from the \(seat.rawValue.lowercased()); raising or folding are both fine depending on the players behind you."
            } else {
                explanation =
                    "\(handClass.description) is too weak to open from the \(seat.rawValue.lowercased()). Save your chips for stronger starting hands or later seats."
            }
            return PreflopQuestion(
                hero: hero, position: seat, facingPosition: nil, choices: choices, acceptedIndices: accepted,
                context: context, prompt: "Everyone folded to you. Raise or fold?", explanation: explanation)
        }

        // Facing an opening raise.
        let pairs: [(Position, Position)] = [
            (.button, .cutoff), (.button, .underTheGun), (.smallBlind, .button),
            (.bigBlind, .button), (.bigBlind, .cutoff), (.bigBlind, .underTheGun),
        ]
        let (seat, raiser) = pairs.randomElement(using: &random)!
        let reraiseWeight = StandardRanges.reraising(against: raiser)[handClass]
        let callWeight = StandardRanges.calling(from: seat, against: raiser)[handClass]
        let choices = ["Fold", "Call", "Reraise"]
        var accepted = Set<Int>()
        if reraiseWeight >= 0.8 {
            accepted.insert(2)
        } else if reraiseWeight > 0 {
            accepted.insert(2)
            accepted.insert(callWeight > 0 ? 1 : 0)
        }
        if callWeight >= 0.8 {
            accepted.insert(1)
        } else if callWeight > 0 {
            accepted.insert(1)
            accepted.insert(0)
        }
        if accepted.isEmpty { accepted.insert(0) }
        let context =
            "Six-seat table, 100 big blinds deep. \(raiser.rawValue) raises to 2.5 big blinds. Action is on you in the \(seat.rawValue.lowercased())."
        let explanation: String
        if accepted.contains(2) && !accepted.contains(0) && !accepted.contains(1) {
            explanation =
                "\(handClass.description) is strong enough to reraise \(raiser.rawValue.lowercased()) from the \(seat.rawValue.lowercased()). Reraising builds the pot and takes the lead."
        } else if accepted.contains(1) && !accepted.contains(0) {
            explanation =
                seat == .bigBlind
                ? "In the big blind you already have a chip in, so \(handClass.description) gets a good price to call \(raiser.rawValue.lowercased())."
                : "\(handClass.description) plays well as a call from the \(seat.rawValue.lowercased()) against a \(raiser.rawValue.lowercased()) raise."
        } else if accepted == [0] {
            explanation =
                seat == .smallBlind
                ? "From the small blind you act first on every later street, so it is usually best to reraise or fold. \(handClass.description) is a fold here."
                : "Against an opening raise from \(raiser.rawValue.lowercased()), \(handClass.description) is too often behind. Folding saves chips."
        } else {
            explanation =
                "\(handClass.description) is close here against a \(raiser.rawValue.lowercased()) raise; either of the marked plays is fine."
        }
        return PreflopQuestion(
            hero: hero, position: seat, facingPosition: raiser, choices: choices, acceptedIndices: accepted,
            context: context, prompt: "How do you answer the raise?", explanation: explanation)
    }

    func shortStackQuestion() -> ShortStackQuestion {
        var deck = Deck()
        deck.shuffle(using: &random)
        let hero = deck.deal(PokerRules.holeCards)!
        let handClass = try! HandClass(cards: hero)
        let bigBlinds = Int.random(in: 5...12, using: &random)
        let isBubble = Bool.random(using: &random)
        let facingShove = Bool.random(using: &random)
        let effectiveBB = Double(bigBlinds)

        if !facingShove {
            let seats: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind]
            let seat = seats.randomElement(using: &random)!
            let chartSeat = ShortStackChart.Seat(position: seat, playersLeft: isBubble ? 4 : 6)
            let shouldShove = ShortStackChart.goesAllIn(
                handClass, seat: chartSeat, bigBlinds: effectiveBB, width: isBubble ? 0.72 : 1.0)
            let choices = ["Fold", "All-in"]
            let accepted: Set<Int> = [shouldShove ? 1 : 0]
            let bubbleText = isBubble ? " Four players remain and the top three are paid (the bubble)." : ""
            let context =
                "Tournament, \(bigBlinds) big blinds in your stack.\(bubbleText) Everyone folds to you in the \(seat.rawValue.lowercased())."
            let explanation =
                shouldShove
                ? "With \(bigBlinds) big blinds from the \(seat.rawValue.lowercased()), \(handClass.description) is strong enough to move all-in. Picking up the blinds right away adds a big chunk to a short stack."
                : "With \(bigBlinds) big blinds from the \(seat.rawValue.lowercased())\(isBubble ? " on the bubble" : ""), \(handClass.description) is too weak to risk your tournament life. Wait for a better spot."
            return ShortStackQuestion(
                hero: hero, position: seat, bigBlinds: bigBlinds, facingShoveFrom: nil, isBubble: isBubble,
                choices: choices, acceptedIndices: accepted, context: context,
                prompt: "All-in or fold?", explanation: explanation)
        }

        let shoverSeats: [Position] = [.cutoff, .button, .smallBlind]
        let shover = shoverSeats.randomElement(using: &random)!
        let callChips = bigBlinds * 10
        let stackChips = bigBlinds * 10
        let finalCall = ShortStackChart.callsAllIn(
            handClass, call: callChips, chips: stackChips, allInBigBlinds: effectiveBB,
            width: isBubble ? 0.70 : 1.0)
        let choices = ["Fold", "Call all-in"]
        let accepted: Set<Int> = [finalCall ? 1 : 0]
        let bubbleText = isBubble ? " Four players remain and the top three are paid (the bubble)." : ""
        let context =
            "Tournament, \(bigBlinds) big blinds deep.\(bubbleText) \(shover.rawValue) goes all-in for \(bigBlinds) big blinds. Action is on you in the big blind."
        let explanation =
            finalCall
            ? "Against an all-in from the \(shover.rawValue.lowercased()) at \(bigBlinds) big blinds, \(handClass.description) holds up well enough to call."
            : "Calling off your tournament life requires a stronger hand than going all-in first\(isBubble ? ", especially on the bubble" : ""). \(handClass.description) is a fold here."
        return ShortStackQuestion(
            hero: hero, position: .bigBlind, bigBlinds: bigBlinds, facingShoveFrom: shover, isBubble: isBubble,
            choices: choices, acceptedIndices: accepted, context: context,
            prompt: "Call all-in or fold?", explanation: explanation)
    }

    func postflopQuestion() throws -> PostflopQuestion {
        let cards = deal(boardCount: PokerRules.flopBoardCards)
        let actsLast = Bool.random(using: &random)
        let position: Position = actsLast ? .button : .cutoff
        let pot = Int.random(in: 12...24, using: &random)
        let stack = Int.random(in: 80...180, using: &random)
        let isWet = BoardRead.isWetBoard(cards.board)
        let opponentHands = StandardRanges.calling(from: .bigBlind, against: position)
        let chance = try estimate(cards, range: opponentHands)
        let draw = try DrillDraw(hero: cards.hero, board: cards.board)
        let choices = ["Check", "Small bet (1/3 pot)", "Big bet (2/3 pot)"]

        var accepted = Set<Int>()
        let explanation: String
        if chance >= 0.68 {
            if isWet {
                accepted = [2]
                explanation =
                    "You have a strong hand (\(ChanceWording.estimate(chance)) chance to win) on a board with draws. Bet bigger to charge drawing hands for the next card."
            } else {
                accepted = [1, 2]
                explanation =
                    "You have a strong hand (\(ChanceWording.estimate(chance)) chance to win) on a dry board. A small bet keeps weaker hands calling, and a bigger bet also builds the pot."
            }
        } else if chance >= 0.45 {
            if actsLast && !isWet {
                accepted = [0, 1]
                explanation =
                    "You have a medium-strength hand (\(ChanceWording.estimate(chance)) chance to win) acting last on a dry board. Checking controls the pot, and a small bet can get called by worse."
            } else {
                accepted = [0]
                explanation =
                    "You have a medium-strength hand (\(ChanceWording.estimate(chance)) chance to win). Checking keeps the pot small when only better hands would pay a big bet."
            }
        } else if draw.count >= 8 {
            accepted = isWet ? [0, 2] : [0, 1]
            explanation =
                "You have a strong draw (\(draw.count) cards complete it). Betting can win the pot right away or build it when you hit, and checking to see a free card is also fine."
        } else {
            accepted = actsLast && !isWet ? [0, 1] : [0]
            explanation =
                actsLast && !isWet
                ? "You missed the flop (\(ChanceWording.estimate(chance)) chance to win), though acting last on a dry board lets a small bet take it down sometimes. Checking is always safe."
                : "You missed a board that hits a caller often (\(ChanceWording.estimate(chance)) chance to win). Checking saves chips instead of bluffing into a tough spot."
        }
        let seatLine =
            actsLast
            ? "You raised before the flop and act last after the big blind checks."
            : "You raised before the flop and act first against the button."
        let textureLine =
            isWet ? "Several flush or straight draws are possible." : "There are few obvious draws on this board."
        let context = "Pot is \(pot), stacks are \(stack) behind. \(seatLine) \(textureLine)"
        return PostflopQuestion(
            deal: cards, position: position, actsLast: actsLast, pot: pot, stack: stack, isWet: isWet,
            choices: choices, acceptedIndices: accepted, context: context,
            prompt: "What is your best flop play?", explanation: explanation)
    }

    func riverQuestion() throws -> RiverQuestion {
        let cards = deal(boardCount: PokerRules.riverBoardCards)
        let opponent = TableSettings().opponents.randomElement(using: &random)!
        let position = DrillRules.seatPositions[opponent.id]
        let (pot, bet) = amounts()
        let stack = max(bet * 2, Int.random(in: 80...200, using: &random))
        let facingBet = Bool.random(using: &random)
        let opponentHands =
            position == .bigBlind
            ? StandardRanges.calling(from: .bigBlind, against: .button)
            : StandardRanges.opening(for: position)
        let chance = try estimate(cards, range: opponentHands)

        // When a native endgame engine is injected, query it on this exact heads-up river spot!
        if let endgame,
            let result = solveRiverSpot(
                engine: endgame, deal: cards, pot: pot, bet: bet, stack: stack, facingBet: facingBet,
                position: position)
        {
            let choices = facingBet ? ["Fold", "Call"] : ["Check", "Bet"]
            let context =
                facingBet
                ? "River. Pot is \(pot), \(stack) behind. \(opponent.name) bets \(bet)."
                : "River. Pot is \(pot), \(stack) behind. \(opponent.name) checks to you."
            let prompt = facingBet ? "Call or fold on the river?" : "Bet or check on the river?"
            return RiverQuestion(
                deal: cards, opponent: opponent, position: position, pot: pot, bet: bet, stack: stack,
                facingBet: facingBet, choices: choices, acceptedIndices: result.accepted, chance: chance,
                usedEndgame: true, context: context, prompt: prompt, explanation: result.explanation)
        }

        if facingBet {
            let price = try PotOdds.price(call: bet, pot: pot + bet)
            let comparison = try PotOdds.compare(equity: chance, call: bet, pot: pot + bet)
            let accepted: Set<Int> =
                comparison.verdict == .close ? [0, 1] : comparison.verdict == .profitable ? [1] : [0]
            let context = "River. Pot is \(pot), \(stack) behind. \(opponent.name) bets \(bet)."
            let explanation: String
            switch comparison.verdict {
            case .profitable:
                explanation =
                    "You need to win \(ChanceWording.percent(price)) of the time to call, and your hand wins \(ChanceWording.estimate(chance)) against \(opponent.name)'s likely hands. Calling pays."
            case .unprofitable:
                explanation =
                    "You need to win \(ChanceWording.percent(price)) of the time to call, and your hand only wins \(ChanceWording.estimate(chance)) against \(opponent.name)'s likely hands. Folding saves chips."
            case .close:
                explanation =
                    "Your chance to win (\(ChanceWording.estimate(chance))) is right next to the \(ChanceWording.percent(price)) price to call. Either play is fine."
            }
            return RiverQuestion(
                deal: cards, opponent: opponent, position: position, pot: pot, bet: bet, stack: stack,
                facingBet: true, choices: ["Fold", "Call"], acceptedIndices: accepted, chance: chance,
                usedEndgame: false, context: context, prompt: "Call or fold on the river?", explanation: explanation)
        }

        let accepted: Set<Int> = chance >= 0.60 ? [1] : chance >= 0.45 ? [0, 1] : [0]
        let context = "River. Pot is \(pot), \(stack) behind. \(opponent.name) checks to you."
        let explanation =
            chance >= 0.60
            ? "Your hand wins \(ChanceWording.estimate(chance)) against \(opponent.name)'s likely hands. Bet on the river so weaker hands can pay you off."
            : chance >= 0.45
                ? "Your hand is medium strength (\(ChanceWording.estimate(chance)) chance to win). Checking to showdown is safe, and a small bet can sometimes get paid by worse."
                : "Your hand wins only \(ChanceWording.estimate(chance)) when called. Checking saves chips unless you are specifically turning a missed draw into a bluff."
        return RiverQuestion(
            deal: cards, opponent: opponent, position: position, pot: pot, bet: bet, stack: stack,
            facingBet: false, choices: ["Check", "Bet"], acceptedIndices: accepted, chance: chance,
            usedEndgame: false, context: context, prompt: "Bet or check on the river?", explanation: explanation)
    }

    private func solveRiverSpot(
        engine: any EndgameEngine, deal: DrillDeal, pot: Int, bet: Int, stack: Int, facingBet: Bool,
        position: Position
    ) -> (accepted: Set<Int>, explanation: String)? {
        let board = deal.board
        let baseRange =
            position == .bigBlind
            ? StandardRanges.calling(from: .bigBlind, against: .button)
            : StandardRanges.opening(for: position)
        let prior = baseRange.combinations(excluding: board)
        guard prior.count >= 4 else { return nil }
        let heroRange = EndgameDecision.includingOwnHand(deal.hero, in: prior)
        let clampedBet = min(bet, stack)
        let line: [EndgameAction] = facingBet ? [.bet(clampedBet)] : [.check]
        let spot = EndgameSpot(
            board: board, pot: pot, stack: stack,
            first: prior, second: heroRange, line: line)
        guard let request = try? EndgameCodec.encode(spot, tuning: .init(street: .river)),
            let raw = try? engine.query(request),
            let answer = try? EndgameCodec.decode(raw),
            answer.node == .decision, answer.actor == .second,
            let row = answer.strategy.first(where: { Set($0.cards) == Set(deal.hero) }),
            let evs = row.expectedValues, evs.count == answer.actions.count
        else { return nil }
        var passiveBest = -Double.infinity
        var aggressiveBest = -Double.infinity
        for (index, action) in answer.actions.enumerated() {
            switch action {
            case .fold, .check: passiveBest = max(passiveBest, evs[index])
            case .call, .bet, .raise, .allIn: aggressiveBest = max(aggressiveBest, evs[index])
            }
        }
        guard passiveBest.isFinite || aggressiveBest.isFinite else { return nil }
        let gap = abs(aggressiveBest - passiveBest)
        let close = gap <= Double(max(1, pot)) * 0.03
        let accepted: Set<Int>
        let recommendation: String
        if close {
            accepted = [0, 1]
            recommendation = "Both plays earn nearly the same chips here, so either answer counts."
        } else if aggressiveBest > passiveBest {
            accepted = [1]
            recommendation =
                facingBet
                ? "Calling earns more chips than folding against the full mix of hands your opponent bets here."
                : "Betting earns more chips than checking against the hands your opponent checks here."
        } else {
            accepted = [0]
            recommendation =
                facingBet
                ? "Folding saves chips here: your hand does not beat enough of the hands your opponent bets."
                : "Checking earns more chips than betting here: too many stronger hands would call."
        }
        return (accepted, recommendation)
    }

    func mistakeQuestion() -> MistakeQuestion {
        // Collect Hero's actual costly decisions from HistoryStore records when available.
        let recorded: [(HandRecord, StoredDecision)] = mistakeHands.flatMap { hand in
            hand.decisions.filter { $0.verdict == .costly }.map { (hand, $0) }
        }
        if !recorded.isEmpty {
            let (hand, decision) = recorded[mistakeCursor % recorded.count]
            mistakeCursor += 1
            let choices = ["Fold", "Check / Call", "Bet / Raise"]
            let better = decision.adjustment.title.lowercased()
            let accepted = Self.mistakeChoices(from: better, fallbackHeadline: decision.headline.lowercased())
            let context =
                "From your history (\(hand.position.rawValue), \(decision.street.lowercased())): \(decision.headline). Earlier you made a costly move here."
            let ruleTitle = decision.rule?.title ?? decision.lesson
            let detail = decision.why?.first ?? decision.adjustment.reason
            let explanation = "\(ruleTitle) \(detail)"
            return MistakeQuestion(
                cards: hand.cards, board: hand.board, position: hand.position, street: decision.street,
                context: context, prompt: "If you saw this hand again, which play fits best?",
                choices: choices, acceptedIndices: accepted, explanation: explanation, fromHistory: true)
        }

        // Deterministic fallback spots when Hero hasn't logged costly mistakes yet.
        let presets: [(String, String, Position, String, String, Set<Int>, String)] = [
            (
                "As 4c", "", .underTheGun, "Before the flop",
                "You are first to act at a six-seat table. Five players still act behind you.",
                [0],
                "A big card with a small partner is a trouble hand from an early seat. Folding avoids paying off a stronger ace.",
            ),
            (
                "Kd Jh", "Kc 8s 3d 9h", .button, "Turn",
                "You hold top pair on the turn. A quiet player raises your bet big.",
                [0],
                "One pair is rarely good against a raise on the turn from a quiet player. Folding saves chips.",
            ),
            (
                "Qh Qd", "", .cutoff, "Before the flop",
                "The hijack raises before you. You hold pocket queens with 100 big blinds.",
                [2],
                "Aces, kings, queens, and ace-king should raise again to build the pot and get paid by weaker hands.",
            ),
        ]
        let pick = presets[Int.random(in: presets.indices, using: &random)]
        let cards = pick.0.split(separator: " ").compactMap { Card(String($0)) }
        let board = pick.1.split(separator: " ").compactMap { Card(String($0)) }
        return MistakeQuestion(
            cards: cards, board: board, position: pick.2, street: pick.3,
            context: "Common table mistake (play more hands with the coach on to replay your own): \(pick.4)",
            prompt: "Which play fits best here?",
            choices: ["Fold", "Check / Call", "Bet / Raise"], acceptedIndices: pick.5,
            explanation: pick.6, fromHistory: false)
    }

    private static func mistakeChoices(from recommendation: String, fallbackHeadline: String) -> Set<Int> {
        var accepted = Set<Int>()
        if recommendation.contains("fold") { accepted.insert(0) }
        if recommendation.contains("call") || recommendation.contains("check") { accepted.insert(1) }
        if recommendation.contains("bet") || recommendation.contains("raise") || recommendation.contains("all-in")
            || recommendation.contains("all in")
        {
            accepted.insert(2)
        }
        if !accepted.isEmpty { return accepted }
        // If recommendation text didn't name an action explicitly, exclude the costly action if identifiable.
        if fallbackHeadline.contains("fold") { return [1, 2] }
        if fallbackHeadline.contains("call") { return [0, 2] }
        return [0, 1]
    }
}
