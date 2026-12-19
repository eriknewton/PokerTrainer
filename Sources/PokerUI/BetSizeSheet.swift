import SwiftUI

/// Half-height sheet for choosing any legal bet or raise: quick sizes, a slider, and small-blind steps.
struct BetSizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: GameSession
    var initialAmount: Int? = nil
    @State private var amount = 0.0
    private var isBet: Bool { session.humanLegalActions?.betRange != nil }
    /// One small blind per tap: one chip at the cash table, and a sensible step when tournament blinds are high.
    private var stepSize: Double { Double(max(1, session.smallBlind)) }
    private enum Metrics {
        /// Header, amount, coach line, size chips, slider row and button with their spacing; measured from the layout.
        static let sheetHeight: CGFloat = 372
    }
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.page) {
            header
            if let range = session.wagerRange {
                let chosen = Int(amount.rounded())
                let isAllIn = chosen >= range.upperBound
                Text(session.formatChips(chosen)).font(Theme.number(Theme.TypeScale.display)).monospacedDigit().frame(
                    maxWidth: .infinity
                )
                .accessibilityLabel(
                    session.settings.showStacksInBigBlinds
                        ? session.formatChips(chosen) : "\(chosen) chips")
                // The same grade the coach gives after the play, so moving the slider shows where sizes stop being sound.
                if let verdict = session.wagerAction(amount: chosen).flatMap(session.previewVerdict) {
                    HStack {
                        Text("The coach would grade this size").font(Theme.font(Theme.TypeScale.small))
                            .foregroundStyle(Theme.secondaryText)
                        Spacer()
                        VerdictTag(verdict: StoredVerdict(verdict))
                    }.accessibilityElement(children: .combine)
                }
                HStack(spacing: Theme.Space.medium) {
                    ForEach(choices(in: range)) { choice in
                        Button {
                            amount = Double(choice.amount)
                        } label: {
                            SizeChoiceLabel(
                                title: choice.label, value: session.formatChips(choice.amount),
                                selected: chosen == choice.amount)
                        }.accessibilityLabel("\(choice.label), \(session.formatChips(choice.amount))")
                    }
                }
                HStack(spacing: Theme.Space.regular) {
                    step("minus", stepSize == 1 ? "One chip less" : "\(Int(stepSize)) chips less") {
                        amount = max(Double(range.lowerBound), amount - stepSize)
                    }
                    if range.lowerBound < range.upperBound {
                        let span = range.upperBound - range.lowerBound
                        let sliderStep = span >= Int(stepSize) ? stepSize : 1
                        Slider(
                            value: $amount, in: Double(range.lowerBound)...Double(range.upperBound),
                            step: sliderStep
                        )
                        .accessibilityLabel("Amount in chips")
                    } else {
                        Spacer()
                    }
                    step("plus", stepSize == 1 ? "One chip more" : "\(Int(stepSize)) chips more") {
                        amount = min(Double(range.upperBound), amount + stepSize)
                    }
                }
                let ctaTitle =
                    isAllIn
                    ? "All-in (\(session.formatChips(chosen)))"
                    : "\(isBet ? "Bet" : "Raise to") \(session.formatChips(chosen))"
                ActionButton(title: ctaTitle, primary: true) {
                    guard let action = session.wagerAction(amount: chosen) else { return }
                    dismiss()
                    Task { await session.act(action) }
                }
            } else {
                Text("This decision has ended.").font(Theme.font()).foregroundStyle(Theme.secondaryText)
            }
        }.padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.regular).padding(.bottom, Theme.Space.page)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary).buttonStyle(.plain)
            .preferredColorScheme(.dark)
            .presentationDetents([.height(Metrics.sheetHeight)]).presentationDragIndicator(.visible)
            .presentationBackground(Theme.background)
            .onAppear {
                let fallback = session.betChoices.dropFirst().first?.amount ?? session.wagerRange?.lowerBound ?? 0
                let starting = initialAmount ?? fallback
                if let range = session.wagerRange {
                    amount = Double(min(range.upperBound, max(range.lowerBound, starting)))
                } else {
                    amount = Double(starting)
                }
            }
    }
    /// The table's quick sizes, plus all-in when betting (deduplicated if a preset already reaches all-in).
    private func choices(in range: ClosedRange<Int>) -> [BetChoice] {
        guard isBet else { return session.betChoices }
        if session.betChoices.contains(where: { $0.amount == range.upperBound }) { return session.betChoices }
        return session.betChoices + [BetChoice(label: "All-in", amount: range.upperBound)]
    }
    private func step(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                .frame(width: Theme.Size.touch, height: Theme.Size.touch)
                .background(Theme.secondaryButton, in: Circle())
                .overlay(Circle().stroke(Theme.secondaryBorder, lineWidth: Theme.Space.hairline))
        }.accessibilityLabel(label)
    }
    private var header: some View {
        HStack {
            Text(isBet ? "Bet" : "Raise to").font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            Spacer()
            Button("Cancel") { dismiss() }.font(Theme.font(Theme.TypeScale.body, weight: .medium)).foregroundStyle(
                Theme.secondaryText
            )
            .frame(minWidth: Theme.Size.touch, minHeight: Theme.Size.touch)
        }
    }

}
