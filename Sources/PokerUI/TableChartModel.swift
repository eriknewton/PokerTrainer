import PokerCore
import SwiftUI

/// The human's first-decision seat and marked cards, retained through the end of the hand.
public struct TableChartModel: Equatable, Sendable {
    public let position: Position
    public let cards: [Card]
    public let opener: Position?
    public var assumedOpener: Position { opener ?? .button }
    public var markedHand: HandClass? { try? HandClass(cards: cards) }
    public init(position: Position, cards: [Card], opener: Position? = nil) {
        self.position = position
        self.cards = cards
        self.opener = opener
    }
    public var summary: String {
        guard let hand = markedHand else { return "Your cards have not been dealt yet." }
        let holding: String
        if hand.kind == .pair {
            holding = "a pair of \(hand.high.spokenPlural)"
        } else {
            holding =
                "\(hand.high.spokenName.lowercased()) \(hand.low.spokenName.lowercased()) \(hand.kind == .suited ? "suited (same suit)" : "offsuit (two different suits)")"
        }
        return "You are in the \(position.rawValue.lowercased()) with \(holding)."
    }
}

/// A dismissible table presentation of the shared starting-hand chart.
public struct TableChartSheet: View {
    let model: TableChartModel
    let done: () -> Void
    public init(model: TableChartModel, done: @escaping () -> Void) {
        self.model = model
        self.done = done
    }
    public var body: some View {
        VStack(spacing: Theme.Space.none) {
            HStack {
                Text("Starting-hand chart").font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                Spacer()
                Button("Done", action: done).font(Theme.font(Theme.TypeScale.body, weight: .medium))
                    .frame(minWidth: Theme.Size.touch, minHeight: Theme.Size.touch)
            }.padding(.horizontal, Theme.Space.page).frame(height: Theme.Size.header)
            StartingHandsView(table: model)
        }.background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary)
            .buttonStyle(.plain).preferredColorScheme(.dark)
    }
}
