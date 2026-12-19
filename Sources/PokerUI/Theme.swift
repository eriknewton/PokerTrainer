import PokerCore
import SwiftUI

/// The approved blue-plane palette, system type scale, and shared layout measurements.
public enum Theme {
    public static let background = color(0x0D1420)
    public static let surface = color(0x162033)
    public static let border = color(0x2A3A56)
    public static let secondaryButton = color(0x1C2A42)
    public static let secondaryBorder = color(0x3A507A)
    public static let text = color(0xEEF2F8)
    public static let secondaryText = color(0xA8B4C8)
    public static let dim = color(0x8D9AB0)
    public static let felt = color(0x8082D6)
    public static let ink = color(0x0B1626)
    public static let primary = color(0x50B6FE)
    public static let timer = color(0x2297FA)
    public static let azure = color(0x7ED8FA)
    public static let active = color(0x94AEFE)
    public static let cardFace = color(0xF4F1EA)
    public static let redSuit = color(0xB42318)
    public static let blackSuit = color(0x1B1B1B)
    // Supporting neutrals and felt outline sampled directly from the approved HTML.
    public static let rail = color(0x070B13)
    public static let divider = color(0x1E2B42)
    public static let emptyCard = color(0x4B4DA0)
    public static let switchBorder = color(0x5576A6)
    /// Action colors in the coach's what-if box: raising and betting green, folding orange.
    public static let raiseAction = color(0x5FD38D)
    public static let foldAction = color(0xF59E5B)
    /// Order-of-play rings: who bets first before the flop (amber) and after it (teal).
    public static let beforeFlopRing = color(0xFFB443)
    public static let afterFlopRing = color(0x22D3C5)
    private static func color(_ rgb: UInt32) -> Color {
        let channelMask: UInt32 = 255
        let channelScale = 255.0
        let redShift: UInt32 = 16
        let greenShift: UInt32 = 8
        return Color(
            red: Double((rgb >> redShift) & channelMask) / channelScale,
            green: Double((rgb >> greenShift) & channelMask) / channelScale,
            blue: Double(rgb & channelMask) / channelScale)
    }
    /// Font sizes in points from the approved screens.
    public enum TypeScale {
        public static let chart: CGFloat = 9.5
        public static let tiny: CGFloat = 11
        public static let caption: CGFloat = 12
        public static let small: CGFloat = 13
        public static let body: CGFloat = 14
        public static let row: CGFloat = 15
        public static let subtitle: CGFloat = 16
        public static let button: CGFloat = 17
        public static let card: CGFloat = 21
        public static let pot: CGFloat = 20
        public static let number: CGFloat = 22
        public static let title: CGFloat = 28
        public static let hero: CGFloat = 30
        public static let display: CGFloat = 44
    }
    /// Repeated gaps and insets in points.
    public enum Space {
        public static let none: CGFloat = 0
        public static let tagVertical: CGFloat = 5
        public static let optionRow: CGFloat = 11
        public static let coachBottom: CGFloat = 20
        public static let coachTracking: CGFloat = 0.88
        public static let hairline: CGFloat = 1
        public static let micro: CGFloat = 2
        public static let tight: CGFloat = 4
        public static let small: CGFloat = 6
        public static let medium: CGFloat = 8
        public static let ten: CGFloat = 10
        public static let regular: CGFloat = 12
        public static let panel: CGFloat = 14
        public static let page: CGFloat = 16
        public static let large: CGFloat = 24
        public static let bottom: CGFloat = 28
    }
    /// Shared control, card, and board dimensions.
    public enum Size {
        public static let touch: CGFloat = 44
        public static let choice: CGFloat = 48
        public static let header: CGFloat = 52
        public static let button: CGFloat = 56
        public static let row: CGFloat = 58
        public static let toggle: CGFloat = 60
        public static let tab: CGFloat = 72
        public static let avatar: CGFloat = 34
        public static let icon: CGFloat = 22
        public static let cardWidth: CGFloat = 44
        public static let cardHeight: CGFloat = 62
        public static let heroWidth: CGFloat = 62
        public static let heroHeight: CGFloat = 88
        public static let miniWidth: CGFloat = 32
        public static let miniHeight: CGFloat = 44
        public static let backWidth: CGFloat = 22
        public static let backHeight: CGFloat = 30
        public static let dealer: CGFloat = 24
        public static let timerHeight: CGFloat = 4
        public static let chartColumns = 13
        public static let boardSlots = 5
        public static let sheetWidth: CGFloat = 390
    }
    /// Corner radii for the approved component shapes.
    public enum Radius {
        public static let cell: CGFloat = 3
        public static let back: CGFloat = 4
        public static let mini: CGFloat = 5
        public static let card: CGFloat = 6
        public static let hero: CGFloat = 8
        public static let segment: CGFloat = 9
        public static let picker: CGFloat = 10
        public static let seat: CGFloat = 12
        public static let panel: CGFloat = 14
        public static let button: CGFloat = 16
    }
    public static func font(_ size: CGFloat = TypeScale.body, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
    public static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

struct ActionButton: View {
    let title: String
    var primary = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Theme.font(Theme.TypeScale.button, weight: .semibold))
                .frame(maxWidth: .infinity).frame(height: Theme.Size.button)
                .foregroundStyle(primary ? Theme.ink : Theme.text)
                .background(
                    primary ? Theme.primary : Theme.secondaryButton,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.button)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(
                        primary ? .clear : Theme.secondaryBorder, lineWidth: Theme.Space.hairline))
        }.buttonStyle(.plain)
    }
}

struct PlayingCard: View {
    let card: Card
    var size: CardSize = .board
    var highlighted = false
    enum CardSize {
        case board, hero, mini, back
        var width: CGFloat {
            switch self {
            case .board: Theme.Size.cardWidth
            case .hero: Theme.Size.heroWidth
            case .mini: Theme.Size.miniWidth
            case .back: Theme.Size.backWidth
            }
        }
        var height: CGFloat {
            switch self {
            case .board: Theme.Size.cardHeight
            case .hero: Theme.Size.heroHeight
            case .mini: Theme.Size.miniHeight
            case .back: Theme.Size.backHeight
            }
        }
        var font: CGFloat {
            switch self {
            case .board: Theme.TypeScale.card
            case .hero: Theme.TypeScale.hero
            case .mini: Theme.TypeScale.row
            case .back: Theme.TypeScale.tiny
            }
        }
        var radius: CGFloat {
            switch self {
            case .board: Theme.Radius.card
            case .hero: Theme.Radius.hero
            case .mini: Theme.Radius.mini
            case .back: Theme.Radius.back
            }
        }
    }
    var body: some View {
        VStack(spacing: Theme.Space.micro) {
            Text(card.rank == .ten ? "10" : card.rank.description).font(Theme.number(size.font, weight: .bold))
            Text(card.suit.symbol).font(Theme.font(size.font * Metrics.suitScale, weight: .bold))
        }.foregroundStyle(card.suit == .hearts || card.suit == .diamonds ? Theme.redSuit : Theme.blackSuit)
            .frame(width: size.width, height: size.height)
            .background(Theme.cardFace, in: RoundedRectangle(cornerRadius: size.radius))
            .overlay(
                RoundedRectangle(cornerRadius: size.radius).stroke(
                    highlighted ? Theme.azure : .clear, lineWidth: Theme.Space.micro)
            )
            .accessibilityElement(children: .ignore).accessibilityLabel(
                card.spokenLabel + (highlighted ? ", highlighted" : ""))
    }
    private enum Metrics { static let suitScale = 0.7 }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(Theme.font(Theme.TypeScale.caption, weight: .semibold)).tracking(
            Theme.Space.hairline
        ).foregroundStyle(Theme.secondaryText)
    }
}

struct ChoiceStrip<Value: Hashable>: View {
    let values: [Value]
    @Binding var selected: Value
    let label: (Value) -> String
    var body: some View {
        HStack(spacing: Theme.Space.micro) {
            ForEach(values, id: \.self) { value in
                Button {
                    selected = value
                } label: {
                    Text(label(value)).font(
                        Theme.font(Theme.TypeScale.body, weight: selected == value ? .semibold : .medium)
                    )
                    .frame(maxWidth: .infinity).frame(minHeight: Theme.Size.touch)
                    .background(
                        selected == value ? Theme.primary : .clear,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.segment)
                    )
                    .foregroundStyle(selected == value ? Theme.ink : Theme.secondaryText)
                }.buttonStyle(.plain).accessibilityAddTraits(selected == value ? .isSelected : [])
            }
        }.padding(Theme.Space.micro).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.seat))
    }
}
