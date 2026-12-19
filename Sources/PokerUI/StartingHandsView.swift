import PokerCore
import SwiftUI

/// Standard opening ranges for the five six-handed positions that can open the pot.
public struct StartingHandsView: View {
    private static let seatColumns = 3
    private static let positions: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind]
    @State private var position: Position = .cutoff
    let lastHand: [Card]
    private let tableContext: TableChartModel?
    public init(lastHand: [Card] = []) {
        self.lastHand = lastHand
        tableContext = nil
    }
    public init(table model: TableChartModel) {
        lastHand = model.cards
        tableContext = model
        _position = State(initialValue: model.position)
    }
    private var shownPositions: [Position] { tableContext == nil ? Self.positions : Self.positions + [.bigBlind] }
    private var handLabel: String { tableContext == nil ? "Your last hand" : "Your hand" }
    private var hasOpeningRange: Bool { position != .bigBlind }
    private var opener: Position { tableContext?.assumedOpener ?? .button }
    private var range: HandRange {
        hasOpeningRange
            ? StandardRanges.opening(for: position) : StandardRanges.calling(from: .bigBlind, against: opener)
    }
    private func frequency(_ hand: HandClass) -> Double {
        if hasOpeningRange { return range[hand] }
        if StandardRanges.reraising(against: opener)[hand] > 0 { return 1 }
        return range[hand] > 0 ? CoachThresholds.smallBet : 0
    }
    private func play(_ hand: HandClass) -> String {
        if !hasOpeningRange {
            if frequency(hand) == 1 { return "raise again" }
            if frequency(hand) > 0 { return "call" }
            return "fold"
        }
        if frequency(hand) == 1 { return "raise" }
        if frequency(hand) > 0 { return "sometimes raise" }
        return "fold"
    }
    private var lastClass: HandClass? { try? HandClass(cards: lastHand) }
    private var percentage: String { String(format: "%.0f", range.percentage) }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.panel) {
                tableSummary
                heading
                positionPicker
                handGrid
                chartLegend
                lastHandPanel
                Text(
                    hasOpeningRange
                        ? "Standard hands for the first raise, not for calling a raise. Suited means both cards share a suit; sometimes means mixing raises and folds."
                        : "These hands assume one ordinary raise. Larger or repeated raises need stronger hands. Some suited aces only raise again sometimes."
                )
                .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
            }.padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.large).padding(.bottom, Theme.Space.page)
        }.background(Theme.background).foregroundStyle(Theme.text)
    }
    private var openerExplanation: String {
        tableContext?.opener == nil
            ? "This assumes a late-seat raise from the button." : "This uses the first raiser in this hand."
    }
    private var positionExplanation: String {
        switch position {
        case .underTheGun: "You act first before the flop, with five players behind you."
        case .hijack: "You act before the cutoff, with four players behind you."
        case .cutoff: "You sit one seat before the dealer button."
        case .button: "You act last after the flop."
        case .smallBlind: "Only the big blind is left before the flop, but you act first afterward."
        default: ""
        }
    }
    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: Theme.Space.small) {
            RoundedRectangle(cornerRadius: Theme.Radius.cell).fill(color).frame(
                width: Theme.Space.regular, height: Theme.Space.regular)
            Text(title).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
        }
    }
    private static let grid: [HandClass] = {
        let ranks = Array(Rank.allCases.reversed())
        return ranks.indices.flatMap { row in
            ranks.indices.map { column in
                let high = max(ranks[row], ranks[column])
                let low = min(ranks[row], ranks[column])
                let suffix: String
                if row == column {
                    suffix = ""
                } else if column > row {
                    suffix = "s"
                } else {
                    suffix = "o"
                }
                return HandClass(high.description + low.description + suffix)!
            }
        }
    }()
    @ViewBuilder private var tableSummary: some View {
        if let tableContext {
            Text(tableContext.summary).font(Theme.font()).fixedSize(horizontal: false, vertical: true)
            Text("This chart covers the first decision of the hand.")
                .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SectionLabel(text: "Starting hands")
            Text("From the \(position.rawValue.lowercased())").font(Theme.number(Theme.TypeScale.title))
            Text(
                hasOpeningRange
                    ? "Everyone before you folded. \(positionExplanation) Standard starting hands raise about \(percentage)% of hands here."
                    : "These are standard hands to continue against an ordinary raise from the \(opener.rawValue.lowercased()). \(openerExplanation)"
            )
            .font(Theme.font()).foregroundStyle(Theme.secondaryText).lineSpacing(Theme.Space.tight)
        }
    }

    private var positionPicker: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible()), count: Self.seatColumns),
            spacing: Theme.Space.small
        ) {
            ForEach(shownPositions, id: \.self) { seat in
                Button {
                    position = seat
                } label: {
                    Text(seat.rawValue).font(Theme.font(Theme.TypeScale.caption, weight: .medium))
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).frame(
                            minHeight: Theme.Size.touch
                        )
                        .foregroundStyle(position == seat ? Theme.ink : Theme.secondaryText)
                        .background(
                            position == seat ? Theme.primary : Theme.surface,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.picker))
                }.buttonStyle(.plain).accessibilityAddTraits(position == seat ? .isSelected : [])
            }
        }
    }

    private var handGrid: some View {
        GeometryReader { geometry in
            let gaps = CGFloat(Theme.Size.chartColumns - 1) * Theme.Space.micro
            let cellSide = (geometry.size.width - gaps) / CGFloat(Theme.Size.chartColumns)
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: Theme.Space.micro), count: Theme.Size.chartColumns
                ), spacing: Theme.Space.micro
            ) {
                ForEach(Self.grid, id: \.self) { hand in
                    let frequency = frequency(hand)
                    Text(hand.description).font(Theme.font(Theme.TypeScale.chart, weight: .semibold))
                        .frame(width: cellSide, height: cellSide).lineLimit(1)
                        .foregroundStyle(frequency > 0 ? Theme.ink : Theme.dim)
                        .background(
                            cellColor(frequency: frequency),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.cell)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.cell).stroke(
                                lastClass == hand ? Theme.text : .clear, lineWidth: Theme.Space.micro)
                        )
                        .accessibilityLabel(
                            "\(hand.description), \(play(hand))\(lastClass == hand ? ", " + handLabel.lowercased() : "")"
                        )
                }
            }
        }.aspectRatio(1, contentMode: .fit)
    }

    private var chartLegend: some View {
        HStack(spacing: Theme.Space.regular) {
            if hasOpeningRange {
                legend("Raise", Theme.primary)
                legend("Sometimes", Theme.felt)
                legend("Fold", Theme.surface)
            } else {
                legend("Call", Theme.felt)
                legend("Raise again", Theme.primary)
                legend("Fold", Theme.surface)
            }
            Spacer(minLength: 0)
            Text("s suited, o not").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(
                Theme.secondaryText)
        }
    }

    @ViewBuilder private var lastHandPanel: some View {
        if let lastClass {
            HStack(spacing: Theme.Space.regular) {
                HStack(spacing: Theme.Space.tight) {
                    ForEach(lastHand, id: \.self) { PlayingCard(card: $0, size: .mini) }
                }
                VStack(alignment: .leading, spacing: Theme.Space.micro) {
                    Text("\(handLabel): \(play(lastClass))").font(
                        Theme.font(Theme.TypeScale.body, weight: .semibold))
                    Text("Later seats raise more hands, because fewer players are left to act after you.").font(
                        Theme.font(Theme.TypeScale.small)
                    ).foregroundStyle(Theme.secondaryText)
                }
            }.padding(Theme.Space.panel).background(
                Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        }
    }

    private func cellColor(frequency: Double) -> Color {
        if frequency == 1 { return Theme.primary }
        if frequency > 0 { return Theme.felt }
        return Theme.surface
    }

}

#Preview("Standard ranges • cutoff") {
    StartingHandsView(lastHand: [Card("Ks")!, Card("Js")!]).frame(width: Theme.Size.sheetWidth).preferredColorScheme(
        .dark)
}
