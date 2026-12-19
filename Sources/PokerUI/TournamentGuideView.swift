import PokerCore
import SwiftUI

/// "Tournaments: what changes": the Learn page on how tournament play differs from the cash game.
/// Plain English, no poker jargon; reachable from Learn and from the Tournament caption on Setup.
public struct TournamentGuideView: View {
    let backLabel: String
    let back: () -> Void
    public init(backLabel: String = "Learn", back: @escaping () -> Void) {
        self.backLabel = backLabel
        self.back = back
    }

    /// One titled part of the page.
    struct Section: Identifiable {
        let title: String
        let text: String
        var id: String { title }
    }

    static let title = "Tournaments: what changes"
    static let subtitle = "Rising blinds, no buying back in, and why short stacks go all in."
    static let introduction =
        "A tournament uses the same cards and the same betting as the cash game. What changes is what your chips are worth, and that changes how you play them."

    /// The numbers in the text come from the rules and the chart, so the page never disagrees with the table.
    static var sections: [Section] {
        let rise = TournamentRules.handsPerLevel
        let start = TournamentRules.startingChips
        let startBigBlinds = start / TournamentRules.levels[0].big
        let short = Int(ShortStackChart.allInOrFoldBigBlinds)
        let note = Int(ShortStackChart.stackNoteBigBlinds)
        let paid = TournamentRules.placesPaid
        return [
            Section(
                title: "1. You can't buy back in",
                text:
                    "When your chips are gone, you are out. So the chips you lose hurt more than the chips you win help: doubling up is good, but going broke ends your tournament. Take fewer close gambles, most of all near the paid places. Risking all your chips on a coin flip is fine in a cash game and often poor in a tournament."
            ),
            Section(
                title: "2. Count your stack in big blinds",
                text:
                    "The blinds rise every \(rise) hands, so \(start.formatted()) chips is \(startBigBlinds) big blinds at the start and far fewer a few levels later. Your stack in big blinds, not in chips, tells you how to play. Divide your chips by the big blind; the coach shows the count once you have \(note) or fewer."
            ),
            Section(
                title: "3. Deep stack: 40 big blinds or more",
                text:
                    "Play much like the cash game. Choose starting hands by seat, raise to two or three big blinds, and play carefully after the flop. You have room to fold when a hand goes wrong."
            ),
            Section(
                title: "4. Middle stack: 15 to 40 big blinds",
                text:
                    "Raise or fold more, and call less. Calling raises before the flop wears down a stack that cannot afford it. From the cutoff, the button and the small blind, raise more often to take the blinds: they are worth more at every level."
            ),
            Section(
                title: "5. Short stack: \(short) big blinds or fewer",
                text:
                    "Go all in or fold. A normal raise would put in a quarter of your chips, too many to fold afterwards, so make the whole bet now. Your seat decides which hands go all in: fewer from early seats, many more from the button and the small blind, and more again as your stack shrinks. Never make a small raise or a call that leaves you a few chips and no say in the hand."
            ),
            Section(
                title: "6. The bubble",
                text:
                    "The bubble is the moment one more player out means everyone left is paid. Here the top \(paid) are paid, so it comes with \(paid + 1) players left, and the next one out gets nothing. Middle stacks should tighten up and avoid big pots without a very good hand. Big stacks should press them, because a middle stack cannot afford to call. Very short stacks still go all in with good hands: waiting while the blinds eat your chips only makes you shorter."
            ),
            Section(
                title: "7. Two or three players left",
                text:
                    "The blinds come round fast and the winning hands are much weaker, so play many more hands. From the button, raise most hands. With two players left, the button posts the small blind, acts first before the flop and last after it."
            ),
            Section(
                title: "8. A big stack is a weapon",
                text:
                    "With the most chips, you risk part of your stack while the others risk their whole tournament to call you. Raise more often, most of all against players who are short or close to the paid places. Avoid big pots against the one player who can knock you out."
            ),
        ]
    }

    public var body: some View {
        VStack(spacing: Theme.Space.none) {
            HStack {
                Button(action: back) {
                    Label(backLabel, systemImage: "chevron.left").font(Theme.font()).frame(minHeight: Theme.Size.touch)
                }.accessibilityLabel("Back to \(backLabel)")
                Spacer()
            }.padding(.horizontal, Theme.Space.page).frame(height: Theme.Size.header)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.page) {
                    Text(Self.title).font(Theme.number(Theme.TypeScale.title))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.introduction).font(Theme.font()).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Self.sections) { section in
                        VStack(alignment: .leading, spacing: Theme.Space.small) {
                            Text(section.title).font(Theme.font(Theme.TypeScale.row, weight: .semibold))
                            Text(section.text).font(Theme.font()).foregroundStyle(Theme.secondaryText)
                        }.fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                    }
                }.padding(Theme.Space.page)
            }
        }.background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary).buttonStyle(.plain)
    }
}
