import PokerCore
import SwiftUI

// Fixed illustration data stays separate from real deals and cannot enter a GameSession.
enum PreviewData {
    static let main = TableDisplay(
        seats: seats(facingBet: false), board: cards("Kd 8s 3c"), pot: 11, dealer: 1, actor: 0, activeOpponent: 3)
    static let call = TableDisplay(
        seats: seats(facingBet: true), board: cards("Kh 9h 4c"), pot: 19, dealer: 0, actor: 0, activeOpponent: 2)
    static var showdown: TableDisplay {
        var table = main
        table.board = cards("Kd 8s 3c 8h 2d")
        table.actor = nil
        table.activeOpponent = nil
        table.pot = 0
        table.seats[3].cards = cards("Kc 9c")
        table.winners = [0: cards("Ks Kd 8s 8h Js")]
        return table
    }
    static let advice = CallAdvice(
        equity: 0.45, price: 0.30, assumption: "Against the hands Ines usually plays.",
        verdict: "You pay 8 to win 27. Your chance beats the price under this assumption.")
    static let review = coachReview(id: 1, action: .bet(7))
    static let costlyReview = coachReview(id: 2, action: .check)
    static let handReviews = [review, costlyReview]
    private static func coachReview(id: Int, action: PlayerAction) -> DecisionReview {
        let hand = cards("Ks Js")
        let board = cards("Kd 8s 3c")
        let seats = [
            SeatSnapshot(
                playerID: "0", displayName: "You", stack: 195, position: .button, folded: false,
                isAllIn: false, streetBet: 0, totalContribution: 5, holeCards: hand),
            SeatSnapshot(
                playerID: "1", displayName: "Marla", stack: 194, position: .bigBlind, folded: false,
                isAllIn: false, streetBet: 0, totalContribution: 6, holeCards: []),
        ]
        // The fixed fixture supplies distinct cards, a valid acting seat, and legal flop actions.
        let context = try! PolicyContext(
            snapshot: .init(
                state: .flop, seats: seats, button: 0,
                board: board, potTotal: 11, actingSeat: 0),
            legalActions: .init(canFold: true, canCheck: true, callAmount: nil, betRange: 2...195, raiseRange: nil),
            bigBlind: 2)
        let spot = CoachSpot(
            context: context, chanceToWin: 0.80, estimatedOpponentCount: 1,
            assumption: "Against the hands Marla usually plays.",
            opponents: [.init(seat: 1, name: "Marla", personality: .callsALot, position: .bigBlind)])
        return DecisionReview(
            id: id, spot: spot, grade: CoachGrader.grade(spot: spot, played: action),
            context: "Marla checked to you. The pot was 11.")
    }
    static func cards(_ string: String) -> [Card] { string.split(separator: " ").map { Card(String($0))! } }
    private static func seats(facingBet: Bool) -> [SessionSeat] {
        let names = ["You", "Otis", "Ines", "Marla", "Bram", "Suki"]
        let positions: [Position] =
            facingBet
            ? [.button, .smallBlind, .bigBlind, .underTheGun, .hijack, .cutoff]
            : [.cutoff, .button, .smallBlind, .bigBlind, .underTheGun, .hijack]
        let stacks = facingBet ? [207, 203, 168, 162, 240, 201] : [195, 200, 199, 195, 200, 200]
        let styles = ["You", "Cautious", "Aggressive", "Calls a lot", "Wild", "Strong"]
        let liveOpponent = facingBet ? 2 : 3
        return names.indices.map { index in
            let lastAction: String
            if index == liveOpponent {
                lastAction = facingBet ? "Bets 8" : "Checked"
            } else {
                lastAction = "Folds"
            }
            let humanCards = facingBet ? "Ah 7h" : "Ks Js"
            return SessionSeat(
                id: index, name: names[index], stack: stacks[index], position: positions[index],
                personalityLabel: styles[index],
                folded: index != 0 && index != liveOpponent, isAllIn: false,
                currentBet: facingBet && index == liveOpponent ? 8 : 0,
                lastAction: lastAction,
                cards: index == 0 ? cards(humanCards) : [])
        }
    }
}

struct TableScreenPreview: View {
    var facingBet = false
    var showdown = false
    private var display: TableDisplay {
        if showdown { return PreviewData.showdown }
        if facingBet { return PreviewData.call }
        return PreviewData.main
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "chevron.left").frame(width: Theme.Size.touch)
                Spacer()
                VStack {
                    Text(facingBet ? "Hand 19" : "Hand 14")
                    Text("Blinds 1 / 2").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Label("Hint", systemImage: "lightbulb").foregroundStyle(Theme.primary)
            }.font(Theme.font()).padding(.horizontal, Theme.Space.page).frame(height: Theme.Size.header)
            TableCanvas(display: display)
                .frame(height: facingBet ? Metrics.callTableHeight : Metrics.mainTableHeight)
            Spacer(minLength: 0)
            VStack(spacing: Theme.Space.regular) {
                if showdown {
                    Text("You win 46 with two pair, kings and eights.")
                    ActionButton(title: "Next hand", primary: true) {}
                } else {
                    if facingBet { CallAdviceView(advice: PreviewData.advice) }
                    TurnTimer(remaining: facingBet ? 9 : 12, total: 15)
                    if !facingBet {
                        HStack {
                            ForEach(["Third\n4", "Two thirds\n7", "Pot\n11", "Other\n…"], id: \.self) { label in
                                Text(label).multilineTextAlignment(.center).font(Theme.font(Theme.TypeScale.caption))
                                    .frame(maxWidth: .infinity).frame(height: Theme.Size.choice)
                                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.seat))
                            }
                        }
                    }
                    HStack {
                        ActionButton(title: facingBet ? "Fold" : "Check") {}
                        ActionButton(title: facingBet ? "Call 8" : "Bet 7", primary: true) {}
                        if facingBet { ActionButton(title: "Raise") {} }
                    }
                }
            }.padding(.horizontal, Theme.Space.page).padding(.bottom, Theme.Space.large)
        }.frame(width: Theme.Size.sheetWidth, height: Metrics.screenHeight).background(Theme.background)
            .foregroundStyle(Theme.text).preferredColorScheme(.dark)
    }
    private enum Metrics {
        static let mainTableHeight: CGFloat = 556
        static let callTableHeight: CGFloat = 544
        static let screenHeight: CGFloat = 844
    }
}
#Preview("Table • checked to you") { TableScreenPreview() }
#Preview("Table • facing a bet") { TableScreenPreview(facingBet: true) }
#Preview("Table • showdown") { TableScreenPreview(showdown: true) }
