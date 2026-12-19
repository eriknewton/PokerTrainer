/// Replaceable, authored standard ranges for roughly 100-big-blind, six-seat cash play.
/// These are teaching defaults, not computed optimal strategies. No rake is modeled.
/// Basis: PokerStars Learn, “Opening the Pot” (position, suited connectivity, blind steals),
/// https://www.pokerstars.com/poker/learn/lesson/opening-the-pot/ and Upswing Poker,
/// “The Ultimate Guide to 6-Handed Poker” (2018; opening/calling/three-betting principles),
/// https://upswingpoker.com/6-handed-max-poker-strategy/ (consulted 2026-11-13).
/// Exact boundaries and the simplified defense ladders below are author judgments;
/// they are not a copied chart or a licensed hand dataset. All range data lives here.
public enum StandardRanges {
    private static let early = range("55+, A5s+, KTs+, QTs+, JTs, T9s, AJo+, KQo")
    private static let hijack = range("44+, A2s+, K9s+, Q9s+, J9s+, T9s, 98s, 87s, ATo+, KJo+, QJo")
    private static let cutoff = range(
        "22+, A2s+, K7s+, Q8s+, J8s+, T8s+, 98s, 97s, 87s, 86s, 76s, 65s, A8o+, KTo+, QTo+, JTo")
    private static let button = range(
        "22+, A2s+, K2s+, Q5s+, J7s+, T7s+, 97s+, 86s+, 75s+, 64s+, 54s, A2o+, K8o+, Q9o+, J9o+, T9o, 98o")
    private static let smallBlind = range(
        "22+, A2s+, K5s+, Q8s+, J8s+, T8s+, 97s+, 86s+, 76s, 65s, 54s, A7o+, K9o+, QTo+, JTo")
    private static let tightCall = range("55-JJ, AJs-AQs, KQs, QJs, JTs, T9s, AQo")
    private static let looseCall = range("22-JJ, A2s-AJs, K9s+, Q9s+, J9s+, T9s, 98s, 87s, 76s, ATo-AQo, KJo+, QJo")
    private static let blindCall = range(
        "22-JJ, A2s-AJs, K2s+, Q5s+, J7s+, T7s+, 97s+, 86s+, 75s+, 64s+, 54s, A2o-AQo, K8o+, Q9o+, J9o+, T9o, 98o")
    private static let smallBlindCall = HandRange()
    private static let tightRaise = range("QQ+, AK, AQs:0.5")
    private static let looseRaise = range("QQ+, AK, AQs, KQs, A5s:0.5, A4s:0.5")
    /// A broad continuing-range estimate after an unraised pot. Show this assumption to users.
    public static let limped = range(
        "22+, A2s+, K2s+, Q5s+, J7s+, T7s+, 97s+, 86s+, 75s+, 64s+, 54s, A2o+, K8o+, Q9o+, J9o+, T9o, 98o")

    /// Standard first-raise range. The big blind cannot be first to raise after everyone folds;
    /// its empty opening range is intentional. Extra early seats use the six-seat early default.
    public static func opening(for position: Position) -> HandRange {
        switch position {
        case .button: button
        case .smallBlind: smallBlind
        case .bigBlind: HandRange()
        case .hijack: hijack
        case .cutoff: cutoff
        default: early
        }
    }

    /// Standard calling range versus one ordinary (2–3 BB) open, excluding reraises.
    /// Small blind plays a disciplined 3-bet-or-fold strategy; big blind defends wide vs late opens.
    public static func calling(from position: Position, against opener: Position) -> HandRange {
        if position == .smallBlind { return smallBlindCall }
        let late = opener == .button || opener == .cutoff || opener == .smallBlind
        if position == .bigBlind && late { return blindCall }
        return late ? looseCall : tightCall
    }

    /// Simple standard reraising range; half-frequency wheel-ace bluffs only versus late opens.
    public static func reraising(against opener: Position) -> HandRange {
        opener == .button || opener == .cutoff || opener == .smallBlind ? looseRaise : tightRaise
    }

    private static func range(_ notation: String) -> HandRange {
        // Static, tested author data: malformed notation is a programmer error.
        // Every caller uses valid static notation covered by the range tests.
        try! HandRange(notation)
    }
}
