import PokerCore
import SwiftUI

struct TurnTimer: View {
    let remaining: Int?
    let total: Int
    var fraction: Double? = nil
    var body: some View {
        VStack(spacing: Theme.Space.small) {
            HStack {
                Text("Your turn").fontWeight(.semibold)
                Spacer()
                if let remaining { Text("\(remaining) seconds").foregroundStyle(Theme.secondaryText).monospacedDigit() }
            }.font(Theme.font(Theme.TypeScale.small))
            if let remaining, total > 0 {
                let progress = min(1, max(0, fraction ?? (Double(remaining) / Double(total))))
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.divider)
                        Capsule().fill(Theme.timer).frame(width: geometry.size.width * progress)
                            .animation(.linear(duration: 0.12), value: progress)
                    }
                }.frame(height: Theme.Size.timerHeight).accessibilityLabel(
                    "Decision timer, \(remaining) of \(total) seconds left")
            }
        }
    }
}

struct CallAdviceView: View {
    let advice: CallAdvice
    var quietLine: String? = nil
    /// Opens the coach sheet for this call; nil hides the link.
    var why: (() -> Void)? = nil
    var notes: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            if !notes.isEmpty { CoachNotesView(notes: notes) }
            // With cards to come and outs to hit, the outs lead: the chance to hit them sits beside the price,
            // and the chance to win against their likely hands moves to a small line below, since it is
            // still what the grade uses (a made hand can be ahead with few outs).
            if let outs = advice.outs, outs.outs > 0 {
                OutsLine(outs: outs)
                HStack {
                    statistic(
                        outs.byRiver == nil ? "Hit on the river" : "Hit next card",
                        ChanceWording.percent(outs.nextCard), Theme.azure)
                    if let byRiver = outs.byRiver {
                        statistic("Hit by the river", ChanceWording.percent(byRiver), Theme.azure)
                    }
                    statistic("Needed to call", ChanceWording.percent(advice.price), Theme.text)
                }
            } else {
                HStack {
                    statistic("Your chance to win", ChanceWording.chance(advice.equity), Theme.azure)
                    statistic("Needed to call", ChanceWording.percent(advice.price), Theme.text)
                }
            }
            if let quietLine {
                Text(quietLine).font(Theme.font(Theme.TypeScale.tiny)).foregroundStyle(Theme.secondaryText)
            }
            Text(assumptionLine).font(Theme.font(Theme.TypeScale.tiny)).foregroundStyle(Theme.secondaryText)
            HStack(alignment: .firstTextBaseline) {
                Text(advice.verdict).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let why { WhyLink(action: why) }
            }
        }.padding(.vertical, Theme.Space.ten).padding(.horizontal, Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
    /// With outs shown, the chance to win joins the assumption line; otherwise it is the headline above.
    private var assumptionLine: String {
        guard let outs = advice.outs, outs.outs > 0 else { return advice.assumption }
        // The full assumption stays under Why?; one short line keeps the buttons on screen.
        return "Chance to win against their likely hands: \(ChanceWording.chance(advice.equity))"
    }
    private func statistic(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.hairline) {
            Text(label).font(Theme.font(Theme.TypeScale.tiny)).foregroundStyle(Theme.secondaryText)
            Text(value).font(Theme.number(Theme.TypeScale.number)).foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The coach's grade for each nearby play before you act, the rule of thumb behind the first one, and a
/// link to the full coach sheet for it. The grades are the coach's own, so they match the grade after.
struct WhatIfPanel: View {
    let preview: CoachPreview
    var notes: [String] = []
    var outs: HandOuts? = nil
    let why: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            // The outs lead the notes line here rather than taking a row of their own, so the bet sizes and
            // buttons below stay on screen.
            let lines =
                (outs.flatMap { $0.outs > 0 ? [OutsLine(outs: $0, withChances: true).text] : nil } ?? []) + notes
            if !lines.isEmpty { CoachNotesView(notes: lines) }
            // Label and grade side by side when they fit (two choices); stacked for three.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.regular) {
                    ForEach(preview.lines) { line in
                        HStack(spacing: Theme.Space.small) {
                            Text(line.label).font(Theme.font(Theme.TypeScale.small, weight: .semibold))
                                .foregroundStyle(Self.color(line.action))
                            VerdictTag(verdict: StoredVerdict(line.verdict))
                        }.fixedSize().accessibilityElement(children: .combine)
                    }
                    Spacer(minLength: 0)
                }
                HStack(alignment: .top, spacing: Theme.Space.medium) {
                    ForEach(preview.lines) { line in
                        VStack(alignment: .leading, spacing: Theme.Space.tight) {
                            Text(line.label).font(Theme.font(Theme.TypeScale.tiny, weight: .semibold))
                                .foregroundStyle(Self.color(line.action)).lineLimit(1)
                            VerdictTag(verdict: StoredVerdict(line.verdict))
                        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(preview.rule.title).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                WhyLink(action: why)
            }
        }.padding(.vertical, Theme.Space.ten).padding(.horizontal, Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
}

extension WhatIfPanel {
    /// Raising and betting green, folding orange, calling and checking plain: the colors match the play,
    /// not the grade, which the tag beside each one gives.
    static func color(_ action: PlayerAction) -> Color {
        switch action {
        case .raise, .bet: Theme.raiseAction
        case .fold: Theme.foldAction
        case .call, .check: Theme.secondaryText
        }
    }
}

struct WhyLink: View {
    let action: () -> Void
    var body: some View {
        Button("Why?", action: action).font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
            .foregroundStyle(Theme.primary).frame(minWidth: Theme.Size.touch, minHeight: Theme.Size.touch)
            .contentShape(Rectangle())
            .accessibilityHint("Opens the coach's explanation")
    }
}

/// Facts worth noticing at this decision, joined into one short line so the buttons stay on screen.
/// "Your outs: 12 · Flush 9 · Straight 3": the unseen cards that improve your hand, by the hand they
/// make. `withChances` adds the chance to hit, for panels that have no statistics row of their own.
struct OutsLine: View {
    let outs: HandOuts
    var withChances = false
    var body: some View {
        Label {
            Text(text).lineLimit(1).minimumScaleFactor(0.85)
        } icon: {
            Image(systemName: "rectangle.stack").foregroundStyle(Theme.azure)
        }.font(Theme.font(Theme.TypeScale.tiny, weight: .semibold)).foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text)
    }
    var text: String {
        var line = "\(withChances ? "Outs" : "Your outs"): \(outs.outs)"
        // One group already names itself in the count; more than one lists each.
        line += outs.groups.count == 1 ? " for \(outs.groups[0].phrase)" : " · " + outs.summary
        guard withChances else { return line }
        line += " · \(ChanceWording.percent(outs.nextCard)) "
        line += outs.byRiver.map { "next card · \(ChanceWording.percent($0)) by river" } ?? "on the river"
        return line
    }
}

struct CoachNotesView: View {
    let notes: [String]
    var body: some View {
        Label {
            Text(notes.joined(separator: " · ")).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "eye").foregroundStyle(Theme.dim)
        }.font(Theme.font(Theme.TypeScale.tiny)).foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Coach notes: " + notes.joined(separator: ". "))
    }
}

/// The coach sheet for a play not yet made, with the timer paused while it is open.
struct WhatIfSheet: View {
    let detail: StoredDecision
    let done: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                CoachDecisionView(review: detail).padding(.horizontal, Theme.Space.page)
                    .padding(.bottom, Theme.Space.page)
            }
            .navigationTitle("What if")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
            .background(Theme.background)
        }
        .foregroundStyle(Theme.text).tint(Theme.primary).preferredColorScheme(.dark)
        .presentationBackground(Theme.background)
    }
}

/// One bet-size chip: a small label over the amount, outlined when selected.
struct SizeChoiceLabel: View {
    let title: String
    let value: String
    let selected: Bool
    var body: some View {
        VStack(spacing: Theme.Space.hairline) {
            Text(title).font(Theme.font(Theme.TypeScale.tiny)).foregroundStyle(
                selected ? Theme.primary : Theme.secondaryText
            ).lineLimit(1)
            Text(value).font(Theme.font(Theme.TypeScale.body, weight: .semibold))
        }.frame(maxWidth: .infinity).frame(height: Theme.Size.choice)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.seat))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.seat).stroke(
                    selected ? Theme.primary : Theme.border, lineWidth: Theme.Space.hairline))
    }
}
