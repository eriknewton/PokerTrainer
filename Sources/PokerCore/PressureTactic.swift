/// A decision, and the pressure move behind it when a pro made it.
public struct PolicyDecision: Sendable, Equatable {
    public let action: PlayerAction
    public let tactic: PressureTactic?
    public init(action: PlayerAction, tactic: PressureTactic? = nil) {
        self.action = action
        self.tactic = tactic
    }
}

/// The pros' pressure moves, named in plain English, with what each does to you and how to answer it.
/// The coach shows these after a hand; it never says whether a move was a bluff unless the cards were shown.
public enum PressureTactic: String, Codable, Sendable, CaseIterable {
    case steal
    case isolate
    case lightReraise
    case squeeze
    case fourBet
    case followUp
    case barrel
    case scareCard
    case overbet
    case riverPressure
    case afterChecks
    case takeAway
    case checkRaise
    case raiseBet
    case trap
    case thinValue
    case stackPressure
    case showBluff
    case showStrength

    /// A short name for the move.
    public var title: String {
        switch self {
        case .steal: "Stealing the blinds"
        case .isolate: "Raising over a limp"
        case .lightReraise: "A light reraise"
        case .squeeze: "The squeeze"
        case .fourBet: "Reraising your reraise"
        case .followUp: "The follow-up bet"
        case .barrel: "The second barrel"
        case .scareCard: "Betting the scare card"
        case .overbet: "The overbet"
        case .riverPressure: "River pressure"
        case .afterChecks: "Betting after checks"
        case .takeAway: "Taking it away"
        case .checkRaise: "The check-raise"
        case .raiseBet: "Raising your bet"
        case .trap: "The trap"
        case .thinValue: "Thin value"
        case .stackPressure: "Putting your stack at risk"
        case .showBluff: "Showing you a bluff"
        case .showStrength: "Showing you a strong hand"
        }
    }

    /// What the move is, in one or two plain sentences.
    public var whatItIs: String {
        switch self {
        case .steal:
            "A raise from a late seat with a wide range of hands, aimed at the blinds, who must play the rest of the hand from a worse seat."
        case .isolate:
            "A big raise after you just called the blind, to play you alone with the better seat while your hand is capped (you would have raised a strong one)."
        case .lightReraise:
            "A reraise of your opening raise with hands that are not strong, counting on you folding often; strong hands reraise the same way, so you cannot tell them apart."
        case .squeeze:
            "A large reraise after a raise and a call: the raiser is squeezed between the reraise and the caller behind, and the caller's hand is usually too weak to continue."
        case .fourBet:
            "Another reraise after your reraise, with the strongest hands and a few small suited aces, so your reraises stop working."
        case .followUp:
            "The raiser before the flop bets the flop most of the time, whatever it hit, because most flops miss most hands, including yours."
        case .barrel:
            "A second bet on the turn after you called the flop, often with a draw or nothing, because many hands that call once cannot call twice."
        case .scareCard:
            "A bet when the turn or river brings a card that fits their story (an ace, a king, the third card of a suit), whether or not it helped them."
        case .overbet:
            "A bet bigger than the pot. It is made with very strong hands and with bluffs, never with medium hands, so a medium hand cannot call it profitably unless they bluff too often."
        case .riverPressure:
            "A big bet on the last card when your earlier checks or calls showed a medium hand, the kind that folds to a large bet."
        case .afterChecks:
            "A bet as soon as everyone checks, or as soon as you check: a check looks weak, and players who check fold to a bet more often than they should."
        case .takeAway:
            "They called your bet in position with little, and when you checked the next card they bet to take the pot."
        case .checkRaise:
            "A check that invites your bet, then a raise. It is used with strong hands and with draws, and it punishes betting every flop by reflex."
        case .raiseBet:
            "A raise of your bet on a dry board, mostly with hands that can still improve, because a player who bets every flop folds most of those bets to a raise."
        case .trap:
            "A very strong hand played quietly, checking or calling, so you keep betting into it."
        case .thinValue:
            "A bet with a hand only a little better than yours, because you call too often with weaker ones."
        case .stackPressure:
            "A bet sized so that the next bet would be all your chips: calling now means committing your stack later."
        case .showBluff:
            "After you folded, they showed you that they had nothing. It is on purpose: they want you calling more from now on, and their next big bets are more often real hands."
        case .showStrength:
            "After you folded, they showed you a very strong hand. It is on purpose: they want you to believe their bets, so their next ones are more often bluffs."
        }
    }

    /// How to answer it.
    public var counter: String {
        switch self {
        case .steal:
            "Defend the big blind with more hands, and reraise your good hands from the blinds rather than only calling."
        case .isolate:
            "Raise instead of calling the blind with hands worth playing; a limp tells them you are weak."
        case .lightReraise:
            "Call more reraises in position with good hands, and reraise again with your best ones. Folding most of the time is what they count on."
        case .squeeze:
            "Call less with weak hands behind a raise; when you are squeezed, continue with the hands that were close to reraising."
        case .fourBet:
            "Reraise mostly with hands that are happy to put all your chips in; drop the reraise bluffs against this player."
        case .followUp:
            "Do not fold every flop you miss. Call with hands that can improve or beat a bluff, and raise sometimes."
        case .barrel:
            "Decide on the flop whether your hand can call two bets. If it can, do not fold the turn just because they bet again."
        case .scareCard:
            "Ask whether their earlier bets fit the card. A card that changes nothing for their likely hands is a reason to call more, not less."
        case .overbet:
            "Call with hands that beat their bluffs and are not far behind their strong hands; fold the rest. Do not call with a medium pair by habit, and do not fold everything."
        case .riverPressure:
            "Avoid lines that announce a medium hand. On the river, call with hands that beat a bluff when the price is fair."
        case .afterChecks:
            "Check strong hands sometimes too, so a check is not a white flag, and call a small bet after checks more often."
        case .takeAway:
            "When you check after betting, be ready to call; or keep betting your good hands so they cannot take it cheaply."
        case .checkRaise:
            "Bet less often on flops that help the player who checked; with a medium hand facing a check-raise, fold more."
        case .raiseBet:
            "Bet fewer flops with nothing, and call some raises with good hands rather than folding every time."
        case .trap:
            "When a quiet player suddenly raises late, believe it more; with a strong hand of your own, keep betting."
        case .thinValue:
            "Call less with weak pairs when they keep betting; they are betting because you pay."
        case .stackPressure:
            "Before calling, ask whether you are happy to put in the rest. If not, fold now rather than later."
        case .showBluff, .showStrength:
            "One hand tells you almost nothing. Keep deciding by the price to call and by what this player does over many hands, not by the last hand they showed you."
        }
    }

    /// The habit of yours this move attacks, as shown on the read.
    public var targets: String {
        switch self {
        case .steal: "Folding your blind to a late raise"
        case .lightReraise, .squeeze: "Folding to a reraise"
        case .fourBet: "Reraising"
        case .followUp: "Folding to a bet on the flop"
        case .barrel, .scareCard: "Folding to a bet on the turn"
        case .overbet, .riverPressure: "Folding to a bet on the river"
        case .afterChecks, .takeAway: "Checking and then folding"
        case .checkRaise, .raiseBet: "Betting every flop and folding to a raise"
        case .isolate: "Calling the blind instead of raising"
        case .trap: "Betting into a player who has shown no strength"
        case .thinValue: "Calling down with weak pairs"
        case .stackPressure: "Calling once and then folding the rest"
        case .showBluff: "Changing your play after one shown bluff"
        case .showStrength: "Changing your play after one shown hand"
        }
    }

    /// The habit in the read on you that this move feeds on, and a solid regular's rate for it.
    public var readHabit: (rate: KeyPath<PlayerRead, PlayerRead.Rate>, typical: Double, wording: String)? {
        switch self {
        case .steal: (\.foldsBlindToSteal, PopulationHabits.foldsBlindToSteal, "fold your blind to a late raise")
        case .lightReraise, .squeeze: (\.foldsToReraise, PopulationHabits.foldsToReraise, "fold to a reraise")
        case .fourBet: (\.reraises, PopulationHabits.reraises, "reraise an opening raise")
        case .followUp: (\.foldsToFlopBet, PopulationHabits.foldsToFlopBet, "fold to a bet on the flop")
        case .barrel, .scareCard: (\.foldsToTurnBet, PopulationHabits.foldsToTurnBet, "fold to a bet on the turn")
        case .overbet, .riverPressure:
            (\.foldsToRiverBet, PopulationHabits.foldsToRiverBet, "fold to a bet on the river")
        case .checkRaise, .raiseBet: (\.foldsToRaise, PopulationHabits.foldsToRaise, "fold when your bet is raised")
        default: nil
        }
    }
}
