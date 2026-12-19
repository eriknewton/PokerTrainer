import PokerCore
import SwiftUI

/// Consistent chip or big-blind formatting shared across table canvas, controls, and bet sheet.
public enum ChipFormat {
    public static func amount(_ chips: Int, bigBlind: Int, inBigBlinds: Bool) -> String {
        guard inBigBlinds, bigBlind > 0 else { return "\(chips)" }
        let bbs = Double(chips) / Double(bigBlind)
        let rounded = (bbs * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.05 {
            return "\(Int(rounded.rounded())) BB"
        }
        return String(format: "%.1f BB", rounded)
    }
}

/// Step-by-step hand replayer driven by a completed `LedgerHand`'s recorded actions.
public struct HandReplayView: View {
    let hand: HandRecord
    let ledger: LedgerHand
    let close: () -> Void
    @State private var stepIndex: Int = 0

    private struct Step: Identifiable {
        let id: Int
        let street: HandState
        let boardCount: Int
        let potAfter: Int
        let actorName: String
        let description: String
    }

    private var steps: [Step] {
        let actions = ledger.actions ?? []
        let bigBlind = ledger.bigBlind ?? hand.bigBlind ?? TableSettings.bigBlind
        let smallBlind = max(1, bigBlind / 2)
        var pot = smallBlind + bigBlind
        var result: [Step] = [
            Step(
                id: 0, street: .preflop, boardCount: 0, potAfter: pot,
                actorName: "Deal",
                description:
                    "Blinds \(smallBlind)/\(bigBlind) posted. You are in the \(hand.position.rawValue.lowercased())."
            )
        ]
        let names = Dictionary(uniqueKeysWithValues: ledger.opponents.map { ($0.seat, $0.name) })
        for (idx, action) in actions.enumerated() {
            pot += action.paid
            let name = action.seat == TableSettings.humanSeat ? "You" : (names[action.seat] ?? "Seat \(action.seat)")
            let verb: String
            switch action.kind {
            case .fold: verb = "folded"
            case .check: verb = "checked"
            case .call: verb = action.paid > 0 ? "called \(action.paid)" : "called"
            case .bet: verb = "bet \(action.paid)"
            case .raise: verb = "raised (put in \(action.paid))"
            }
            let boardCount: Int
            switch action.street {
            case .preflop: boardCount = 0
            case .flop: boardCount = min(PokerRules.flopBoardCards, hand.board.count)
            case .turn: boardCount = min(PokerRules.turnBoardCards, hand.board.count)
            case .river, .showdown, .complete: boardCount = hand.board.count
            }
            result.append(
                Step(
                    id: idx + 1, street: action.street, boardCount: boardCount, potAfter: pot,
                    actorName: name, description: "\(name) \(verb)."
                ))
        }
        result.append(
            Step(
                id: result.count, street: .complete, boardCount: hand.board.count,
                potAfter: max(pot, ledger.pot), actorName: "Result", description: hand.result
            ))
        return result
    }

    public init(hand: HandRecord, ledger: LedgerHand, close: @escaping () -> Void) {
        self.hand = hand
        self.ledger = ledger
        self.close = close
    }

    public var body: some View {
        let allSteps = steps
        let clamped = min(max(0, stepIndex), max(0, allSteps.count - 1))
        let current = allSteps[clamped]
        NavigationStack {
            VStack(spacing: Theme.Space.none) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.page) {
                        boardPanel(current: current)
                        stepPanel(current: current, index: clamped, total: allSteps.count)
                        actionTimeline(allSteps: allSteps, currentIndex: clamped)
                    }.padding(Theme.Space.page)
                }
                controls(index: clamped, total: allSteps.count)
            }
            .background(Theme.background)
            .navigationTitle("Replay Hand \(hand.handNumber)")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) }
            }
        }
        .foregroundStyle(Theme.text).tint(Theme.primary).preferredColorScheme(.dark)
        .presentationBackground(Theme.background)
    }

    private func boardPanel(current: Step) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.regular) {
            HStack {
                Text(streetLabel(current.street)).font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                    .foregroundStyle(Theme.azure)
                Spacer()
                Text("Pot \(current.potAfter)").font(Theme.number(Theme.TypeScale.subtitle)).monospacedDigit()
            }
            HStack(spacing: Theme.Space.small) {
                ForEach(0..<Theme.Size.boardSlots, id: \.self) { index in
                    if index < current.boardCount, hand.board.indices.contains(index) {
                        PlayingCard(card: hand.board[index])
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    } else {
                        RoundedRectangle(cornerRadius: Theme.Radius.card)
                            .stroke(
                                Theme.emptyCard,
                                style: StrokeStyle(lineWidth: Theme.Space.hairline, dash: [Theme.Space.tight])
                            )
                            .frame(width: Theme.Size.cardWidth, height: Theme.Size.cardHeight)
                    }
                }
            }.frame(maxWidth: .infinity).animation(.easeOut(duration: 0.2), value: current.boardCount)
            HStack(spacing: Theme.Space.regular) {
                Text("Your hand (\(hand.position.rawValue))").font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                HStack(spacing: Theme.Space.tight) {
                    ForEach(hand.cards, id: \.self) { PlayingCard(card: $0, size: .mini) }
                }
            }
        }
        .padding(Theme.Space.panel)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private func stepPanel(current: Step, index: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            HStack {
                Text("Step \(index + 1) of \(total)").font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText).monospacedDigit()
                Spacer()
                Text(current.actorName).font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                    .foregroundStyle(Theme.primary)
            }
            Text(current.description).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private func actionTimeline(allSteps: [Step], currentIndex: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SectionLabel(text: "Action log")
            VStack(spacing: Theme.Space.none) {
                ForEach(allSteps) { step in
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { stepIndex = step.id }
                    } label: {
                        HStack(spacing: Theme.Space.regular) {
                            Text(streetShort(step.street)).font(Theme.font(Theme.TypeScale.tiny, weight: .semibold))
                                .foregroundStyle(step.id == currentIndex ? Theme.ink : Theme.secondaryText)
                                .padding(.horizontal, Theme.Space.small).padding(.vertical, Theme.Space.micro)
                                .background(
                                    step.id == currentIndex ? Theme.primary : Theme.secondaryButton, in: Capsule())
                            Text(step.description).font(Theme.font(Theme.TypeScale.small))
                                .foregroundStyle(step.id <= currentIndex ? Theme.text : Theme.dim)
                                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(2)
                        }.padding(.vertical, Theme.Space.medium).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if step.id != allSteps.last?.id {
                        Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
                    }
                }
            }.padding(.horizontal, Theme.Space.panel)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        }
    }

    private func controls(index: Int, total: Int) -> some View {
        HStack(spacing: Theme.Space.ten) {
            ActionButton(title: "Back") {
                withAnimation(.easeOut(duration: 0.18)) { stepIndex = max(0, index - 1) }
            }.disabled(index <= 0).opacity(index <= 0 ? 0.5 : 1)
            ActionButton(title: index >= total - 1 ? "Restart" : "Next", primary: true) {
                withAnimation(.easeOut(duration: 0.18)) {
                    stepIndex = index >= total - 1 ? 0 : index + 1
                }
            }
        }
        .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.regular)
        .background(Theme.background)
    }

    private func streetLabel(_ street: HandState) -> String {
        switch street {
        case .preflop: "Before the flop"
        case .flop: "Flop"
        case .turn: "Turn"
        case .river: "River"
        case .showdown, .complete: "Hand complete"
        }
    }

    private func streetShort(_ street: HandState) -> String {
        switch street {
        case .preflop: "Pre"
        case .flop: "Flop"
        case .turn: "Turn"
        case .river: "River"
        case .showdown, .complete: "End"
        }
    }
}
