import PokerCore
import SwiftUI

/// The read the pros keep on you, line by line: your rate, a typical player's, and what a pro does about it.
public struct ReadSummary: Sendable, Equatable {
    public enum Lean: Sendable, Equatable { case more, typical, less, unknown }
    public struct Line: Sendable, Equatable, Identifiable {
        public let habit: String
        public let chances: Int
        public let yours: Double?
        public let typical: Double
        public let lean: Lean
        /// What the pros do about it, in a sentence.
        public let consequence: String
        public var id: String { habit }
    }
    /// A rate this far above or below a typical player's counts as a lean.
    public static let leanMargin = PopulationHabits.leanMargin

    public let hands: Int
    public let lines: [Line]

    public init(read: PlayerRead) {
        hands = read.hands
        func line(
            _ habit: String, _ rate: PlayerRead.Rate, typical: Double, minimum: Int, more: String, less: String
        ) -> Line {
            let yours = rate.share(minimum: minimum)
            let lean: Lean
            if let yours {
                lean =
                    yours > typical * (1 + Self.leanMargin)
                    ? .more : yours < typical * (1 - Self.leanMargin) ? .less : .typical
            } else {
                lean = .unknown
            }
            let consequence: String
            switch lean {
            case .more: consequence = more
            case .less: consequence = less
            case .typical: consequence = "About what most players do; nothing special to attack here."
            case .unknown: consequence = "Not enough hands yet (\(rate.chances) of \(minimum) needed)."
            }
            return Line(
                habit: habit, chances: rate.chances, yours: yours, typical: typical, lean: lean,
                consequence: consequence)
        }
        let pre = PopulationHabits.minimumPreflopChances
        let post = PopulationHabits.minimumPostflopChances
        lines = [
            line(
                "Folding to a reraise", read.foldsToReraise, typical: PopulationHabits.foldsToReraise, minimum: pre,
                more: "They reraise your opening raises with many more hands, strong and weak.",
                less: "They reraise you mostly with strong hands, and expect a fight."),
            line(
                "Folding your blind to a late raise", read.foldsBlindToSteal,
                typical: PopulationHabits.foldsBlindToSteal, minimum: pre,
                more: "They raise from the late seats with almost anything when you are in the blinds.",
                less: "They steal your blinds less and raise stronger hands."),
            line(
                "Reraising an opening raise", read.reraises, typical: PopulationHabits.reraises, minimum: pre,
                more: "They answer your reraises with more 4-bets, including all-ins with medium pairs.",
                less: "When you do reraise, they give you credit for a strong hand."),
            line(
                "Folding to a bet on the flop", read.foldsToFlopBet, typical: PopulationHabits.foldsToFlopBet,
                minimum: post,
                more: "They bet almost every flop against you, whatever it hit.",
                less: "They bet the flop less and keep bluffs for later streets."),
            line(
                "Folding to a bet on the turn", read.foldsToTurnBet, typical: PopulationHabits.foldsToTurnBet,
                minimum: post,
                more: "They fire a second bet on the turn far more often, especially on scary cards.",
                less: "They give up more turns and bet only stronger hands."),
            line(
                "Folding to a bet on the river", read.foldsToRiverBet, typical: PopulationHabits.foldsToRiverBet,
                minimum: post,
                more: "They bluff the river much more, often with big bets.",
                less: "They stop bluffing the river and bet good hands for value instead."),
            line(
                "Folding when your bet is raised", read.foldsToRaise, typical: PopulationHabits.foldsToRaise,
                minimum: post,
                more: "They raise your bets with draws and backdoor hands, expecting you to fold.",
                less: "They raise your bets mostly with strong hands."),
            line(
                "Betting the flop after raising first", read.followsUp, typical: PopulationHabits.followsUp,
                minimum: post,
                more: "They check-raise and raise your flop bets more, because many of them are weak.",
                less: "When you do bet the flop, they give you more credit."),
        ]
    }
}

/// The Patterns panel: what the pros have learned about you.
struct ProsReadPanel: View {
    let summary: ReadSummary
    var practice: ((DrillKind) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.regular) {
            Text("What the pros know about you").font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
            Text(
                "The pros at the Pros table study every hand you have played (\(summary.hands) so far) and attack whatever you do more than most players."
            ).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(summary.lines) { line in
                VStack(alignment: .leading, spacing: Theme.Space.tight) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.habit).font(Theme.font()).frame(maxWidth: .infinity, alignment: .leading)
                        Text(value(line)).font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                            .foregroundStyle(line.lean == .more || line.lean == .less ? Theme.azure : Theme.text)
                    }
                    Text(
                        "Typical \(PatternsView.percent(line.typical)). " + line.consequence
                    ).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let practice, line.lean == .more || line.lean == .less {
                        let target = DrillKind.recommended(forReadHabit: line.habit)
                        Button {
                            practice(target)
                        } label: {
                            Label("Practice: \(target.title)", systemImage: "arrow.right.circle")
                                .font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                                .foregroundStyle(Theme.primary).frame(minHeight: Theme.Size.touch)
                        }.buttonStyle(.plain)
                    }
                }.accessibilityElement(children: .contain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private func value(_ line: ReadSummary.Line) -> String {
        guard let yours = line.yours else { return "Not enough yet" }
        return "You \(PatternsView.percent(yours))"
    }
}

/// After a hand: the pressure moves the pros used on you, what each one is, and how to answer it.
struct ProMovesView: View {
    let notes: [TacticNote]
    var read: PlayerRead?
    let done: () -> Void

    /// "You fold to a reraise 71% of the time over 48 chances; a solid regular, about 60%."
    static func habitSentence(_ tactic: PressureTactic, read: PlayerRead?) -> String? {
        guard let read, let habit = tactic.readHabit else { return nil }
        let rate = read[keyPath: habit.rate]
        guard let share = rate.share(minimum: PopulationHabits.minimumPreflopChances) else { return nil }
        return
            "You \(habit.wording) \(PatternsView.percent(share)) of the time over \(rate.chances) chances; a solid regular, about \(PatternsView.percent(habit.typical))."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.page) {
                    Text(
                        "The coach names the move, never whether it was a bluff: the pros make the same moves with strong hands, which is the point."
                    ).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(notes) { note in
                        VStack(alignment: .leading, spacing: Theme.Space.regular) {
                            Text("\(note.name): \(note.tactic.title)")
                                .font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
                            Text(
                                GameSession.streetName(note.street).prefix(1).uppercased()
                                    + GameSession.streetName(note.street).dropFirst()
                            )
                            .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                            Text(note.tactic.whatItIs).font(Theme.font()).fixedSize(horizontal: false, vertical: true)
                            if let sentence = Self.habitSentence(note.tactic, read: read) {
                                Text(sentence).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.active)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text("It works on: \(note.tactic.targets.lowercased()).")
                                .font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.active)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Your answer: \(note.tactic.counter)").font(Theme.font())
                                .foregroundStyle(Theme.azure).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                    }
                }.padding(Theme.Space.page)
            }
            .background(Theme.background)
            .navigationTitle("Moves used on you")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
        .foregroundStyle(Theme.text).tint(Theme.primary).preferredColorScheme(.dark)
        .presentationBackground(Theme.background)
    }
}
