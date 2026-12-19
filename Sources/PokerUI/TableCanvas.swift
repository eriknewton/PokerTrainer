import PokerCore
import SwiftUI

/// Privacy-safe table drawing model, also used by deterministic screen previews.
public struct TableDisplay: Sendable {
    var seats: [SessionSeat]
    var board: [Card]
    var pot: Int
    var dealer: Int
    var actor: Int?
    var activeOpponent: Int?
    var winners: [Int: [Card]]
    /// Tournament only: finishing places of the players already out, by seat.
    var places: [Int: Int] = [:]
    /// Who bets first before the flop and after it, for the order-of-play rings; nil when they are off.
    var firstToAct: FirstToAct?
    var bigBlind: Int = TableSettings.bigBlind
    var showStacksInBigBlinds: Bool = false
    @MainActor init(session: GameSession) {
        seats = session.seats
        board = session.board
        pot = session.pot
        dealer = session.dealerSeat
        actor = session.actingSeat
        winners = session.winningCards
        places = session.places
        bigBlind = session.bigBlind
        showStacksInBigBlinds = session.settings.showStacksInBigBlinds
        activeOpponent = session.actingSeat == TableSettings.humanSeat ? session.lastActingOpponent : session.actingSeat
        if session.settings.showOrder, session.handNumber > 0, !session.isComplete {
            firstToAct = Self.firstToAct(seats: seats, beforeFlopRound: board.isEmpty)
        }
    }

    /// The seats that bet first in each kind of round.
    struct FirstToAct: Equatable {
        /// The seat left of the big blind: it opens the betting before the flop, folded or not by now.
        let beforeFlop: Int
        /// The first player left of the button still in the hand: it opens every round after the flop.
        let afterFlop: Int
        /// True while the round in progress is the one before the flop.
        let beforeFlopRound: Bool
    }

    /// Uses the same seat orders as the coach's notes, so the rings and the notes never disagree.
    /// Players out of a tournament are left out: they have no turn, and their positions are placeholders.
    static func firstToAct(seats allSeats: [SessionSeat], beforeFlopRound: Bool) -> FirstToAct? {
        func first(_ order: [Position], among candidates: [SessionSeat]) -> Int? {
            candidates.min {
                (order.firstIndex(of: $0.position) ?? .max) < (order.firstIndex(of: $1.position) ?? .max)
            }?.id
        }
        let seats = allSeats.filter { !$0.isOut }
        let acting = seats.filter { !$0.folded && !$0.isAllIn }
        guard let before = first(CoachNotes.beforeFlopOrder, among: seats),
            let after = first(CoachNotes.afterFlopOrder, among: acting.isEmpty ? seats.filter { !$0.folded } : acting)
        else { return nil }
        return FirstToAct(beforeFlop: before, afterFlop: after, beforeFlopRound: beforeFlopRound)
    }
    init(
        seats: [SessionSeat], board: [Card], pot: Int, dealer: Int, actor: Int?, activeOpponent: Int? = nil,
        winners: [Int: [Card]] = [:]
    ) {
        self.seats = seats
        self.board = board
        self.pot = pot
        self.dealer = dealer
        self.actor = actor
        self.activeOpponent = activeOpponent
        self.winners = winners
    }
}

/// The approved six-seat oval. Seat zero remains at the bottom as positions rotate.
public struct TableCanvas: View {
    let display: TableDisplay
    public init(display: TableDisplay) { self.display = display }
    private enum Layout {
        static let width: CGFloat = 390
        static let height: CGFloat = 556
        static let feltWidth: CGFloat = 296
        static let feltHeight: CGFloat = 410
        static let feltRadius: CGFloat = 148
        static let feltCenter = CGPoint(x: 195, y: 265)
        static let rail: CGFloat = 8
        static let seatWidth: CGFloat = 98
        static let topSeatWidth: CGFloat = 116
        static let seats: [CGPoint] = [
            .init(x: 195, y: 534), .init(x: 55, y: 357), .init(x: 55, y: 181),
            .init(x: 195, y: 37), .init(x: 335, y: 181), .init(x: 335, y: 357),
        ]
        static let cards: [CGPoint] = [
            .init(x: 195, y: 446), .init(x: 134, y: 321), .init(x: 136, y: 167),
            .init(x: 195, y: 97), .init(x: 254, y: 167), .init(x: 256, y: 321),
        ]
        /// Action labels sit in a fixed-width strip that starts at the seat's side of the felt and
        /// grows toward the middle, so a long label never covers its own seat box.
        static let actionWidth: CGFloat = 150
        static let actions: [CGPoint] = [
            .init(x: 195, y: 382), .init(x: 185, y: 357), .init(x: 185, y: 202),
            .init(x: 195, y: 128), .init(x: 205, y: 202), .init(x: 205, y: 357),
        ]
        static let actionAlignment: [Alignment] = [.center, .leading, .leading, .center, .trailing, .trailing]
        static let dealers: [CGPoint] = [
            .init(x: 110, y: 444), .init(x: 122, y: 378), .init(x: 90, y: 125),
            .init(x: 270, y: 85), .init(x: 300, y: 125), .init(x: 268, y: 378),
        ]
        static let board = CGPoint(x: 195, y: 259)
        static let pot = CGPoint(x: 195, y: 318)
        static let playerLabelWidth: CGFloat = 270
        /// The two order-of-play rings sit on the felt just inside the rail: before the flop outside,
        /// after the flop inside it.
        static let beforeFlopRingInset: CGFloat = 13
        static let afterFlopRingInset: CGFloat = 20
        /// Left of the top seat's box, which starts at x 137 (195 minus half of 116).
        static let legend = CGPoint(x: 66, y: 30)
        static let legendWidth: CGFloat = 120
    }
    public var body: some View {
        GeometryReader { geometry in
            let scaleX = geometry.size.width / Layout.width
            let scaleY = geometry.size.height / Layout.height
            ZStack(alignment: .topLeading) {
                felt(scaleX: scaleX, scaleY: scaleY)
                orderRings(scaleX: scaleX, scaleY: scaleY)
                opponents(scaleX: scaleX, scaleY: scaleY)
                boardCards(scaleX: scaleX, scaleY: scaleY)
                potLabel(scaleX: scaleX, scaleY: scaleY)
                dealerButton(scaleX: scaleX, scaleY: scaleY)
                humanSeat(scaleX: scaleX, scaleY: scaleY)
            }
        }.foregroundStyle(Theme.text)
    }
    private func format(_ chips: Int) -> String {
        ChipFormat.amount(chips, bigBlind: display.bigBlind, inBigBlinds: display.showStacksInBigBlinds)
    }
    private func seatBox(_ seat: SessionSeat) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.micro) {
            HStack(spacing: Theme.Space.micro) {
                Text(seat.name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(format(seat.stack)).monospacedDigit()
            }.font(Theme.font(Theme.TypeScale.small, weight: .semibold))
            // An out seat's position is a placeholder, so the line says Out instead.
            Text(seat.isOut ? "Out" : seat.positionName).font(Theme.font(Theme.TypeScale.tiny))
                .fixedSize(horizontal: false, vertical: true)
            Text(seatStatus(seat)).font(
                Theme.font(Theme.TypeScale.tiny))
        }.foregroundStyle(seat.folded || seat.isOut ? Theme.dim : Theme.text)
            .opacity(seat.isOut ? Metrics.outOpacity : 1)
            .padding(.horizontal, Theme.Space.ten).padding(.vertical, Theme.Space.medium)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.seat))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.seat).stroke(
                    display.activeOpponent == seat.id ? Theme.active : Theme.border, lineWidth: Theme.Space.hairline)
            )
            .accessibilityElement(children: .combine)
            .overlay { firstToActOutline(seat.id) }
    }
    private func opponentCards(_ seat: SessionSeat) -> some View {
        HStack(spacing: Theme.Space.tight) {
            if seat.cards.isEmpty {
                ForEach(0..<PokerRules.holeCards, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: Theme.Radius.back).fill(Theme.timer)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.back).stroke(
                                Theme.azure, lineWidth: Theme.Space.hairline)
                        )
                        .frame(width: Theme.Size.backWidth, height: Theme.Size.backHeight)
                }
            } else {
                ForEach(seat.cards, id: \.self) { card in
                    PlayingCard(card: card, size: .mini, highlighted: display.winners[seat.id]?.contains(card) == true)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
        }.accessibilityElement(children: seat.cards.isEmpty ? .ignore : .combine)
            .accessibilityLabel(seat.cards.isEmpty ? "\(seat.name) holds two face-down cards" : "\(seat.name)'s cards")
    }
    private enum Metrics {
        static let foldedOpacity = 0.55
        /// A player out of the tournament fades further than a fold: they are not coming back.
        static let outOpacity = 0.45
        static let labelShrink = 0.8
        /// Outlines just outside a seat box that bets first: before the flop outside, after it inside.
        static let outlineGap: CGFloat = 3
        static let outlineWidth: CGFloat = 2.5
        static let currentRing: CGFloat = 6
        static let otherRing: CGFloat = 4
        /// The ring and seat outline for the round not in progress are dimmed to this.
        static let otherRingOpacity = 0.5
        /// The end of each ring fades to this, so a ring reads as starting bright at its seat and running
        /// clockwise, the way betting goes round the table.
        static let ringTail = 0.12
        static let legendSwatch = CGSize(width: 16, height: 4)
        static let heroDot: CGFloat = 9
    }
    private func felt(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Layout.feltRadius)
            .fill(Theme.felt)
            .overlay(
                RoundedRectangle(cornerRadius: Layout.feltRadius).strokeBorder(
                    Theme.rail, lineWidth: Layout.rail)
            )
            .frame(width: Layout.feltWidth * scaleX, height: Layout.feltHeight * scaleY)
            .position(x: Layout.feltCenter.x * scaleX, y: Layout.feltCenter.y * scaleY)
    }

    private func opponents(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        ForEach(display.seats.filter { $0.id != TableSettings.humanSeat }) { seat in
            seatBox(seat).frame(width: (seat.id == 3 ? Layout.topSeatWidth : Layout.seatWidth) * scaleX)
                .position(x: Layout.seats[seat.id].x * scaleX, y: Layout.seats[seat.id].y * scaleY)
            if !seat.folded {
                opponentCards(seat).position(
                    x: Layout.cards[seat.id].x * scaleX, y: Layout.cards[seat.id].y * scaleY)
                if !seat.lastAction.isEmpty || seat.currentBet > 0 {
                    Text(seat.lastAction.isEmpty ? "Blind \(format(seat.currentBet))" : seat.lastAction)
                        .font(Theme.font(Theme.TypeScale.caption, weight: .semibold)).lineLimit(1)
                        .minimumScaleFactor(Metrics.labelShrink)
                        .padding(.horizontal, Theme.Space.small).padding(.vertical, Theme.Space.micro)
                        .foregroundStyle(seat.currentBet > 0 ? Theme.text : Theme.ink)
                        .background(seat.currentBet > 0 ? Theme.background : .clear, in: Capsule())
                        .frame(width: Layout.actionWidth * scaleX, alignment: Layout.actionAlignment[seat.id])
                        .position(x: Layout.actions[seat.id].x * scaleX, y: Layout.actions[seat.id].y * scaleY)
                }
            }
        }
    }

    private func boardCards(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        HStack(spacing: Theme.Space.small) {
            ForEach(0..<Theme.Size.boardSlots, id: \.self) { index in
                if display.board.indices.contains(index) {
                    let card = display.board[index]
                    PlayingCard(card: card, highlighted: display.winners.values.contains { $0.contains(card) })
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else {
                    RoundedRectangle(cornerRadius: Theme.Radius.card)
                        .stroke(
                            Theme.emptyCard,
                            style: StrokeStyle(lineWidth: Theme.Space.hairline, dash: [Theme.Space.tight])
                        )
                        .frame(width: Theme.Size.cardWidth, height: Theme.Size.cardHeight).accessibilityHidden(
                            true)
                }
            }
        }.position(x: Layout.board.x * scaleX, y: Layout.board.y * scaleY)
            .animation(.easeOut(duration: 0.22), value: display.board.count)
    }

    @ViewBuilder private func potLabel(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        // An awarded pot is empty; the result sentence below the table says who won it.
        // One line, so it fits between the board and the lower seats' labels on a short screen.
        if display.pot > 0 {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
                Text("POT").font(Theme.font(Theme.TypeScale.tiny, weight: .semibold)).tracking(
                    Theme.Space.hairline)
                Text(format(display.pot)).font(Theme.number(Theme.TypeScale.pot)).monospacedDigit()
            }.foregroundStyle(Theme.ink).position(x: Layout.pot.x * scaleX, y: Layout.pot.y * scaleY)
                .animation(.easeOut(duration: 0.18), value: display.pot)
        }
    }

    private func dealerButton(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        Text("D").font(Theme.number(Theme.TypeScale.small, weight: .bold))
            .foregroundStyle(Theme.ink).frame(width: Theme.Size.dealer, height: Theme.Size.dealer)
            .background(Theme.cardFace, in: Circle())
            .position(
                x: Layout.dealers[display.dealer].x * scaleX, y: Layout.dealers[display.dealer].y * scaleY
            )
            .accessibilityLabel("Dealer button, at \(display.seats[display.dealer].name)")
    }

    @ViewBuilder private func humanSeat(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        let hero = display.seats[TableSettings.humanSeat]
        if hero.currentBet > 0, !hero.folded {
            Text(hero.lastAction.isEmpty ? "Blind \(format(hero.currentBet))" : format(hero.currentBet))
                .font(Theme.font(Theme.TypeScale.caption, weight: .semibold)).monospacedDigit()
                .padding(.horizontal, Theme.Space.medium).padding(.vertical, Theme.Space.micro)
                .foregroundStyle(Theme.text)
                .background(Theme.background, in: Capsule())
                .overlay(Capsule().stroke(Theme.primary.opacity(0.6), lineWidth: Theme.Space.hairline))
                .position(x: Layout.actions[0].x * scaleX, y: Layout.actions[0].y * scaleY)
                .accessibilityLabel("Your current bet, \(format(hero.currentBet))")
        }
        HStack(spacing: Theme.Space.medium) {
            ForEach(hero.cards, id: \.self) { card in
                PlayingCard(
                    card: card, size: .hero,
                    highlighted: display.winners.isEmpty || display.winners[hero.id]?.contains(card) == true)
            }
        }.opacity(hero.folded ? Metrics.foldedOpacity : 1)
            .position(x: Layout.cards[0].x * scaleX, y: Layout.cards[0].y * scaleY)
        HStack(spacing: Theme.Space.medium) {
            if let first = display.firstToAct {
                if first.beforeFlop == hero.id {
                    Circle().fill(Theme.beforeFlopRing).frame(width: Metrics.heroDot, height: Metrics.heroDot)
                        .accessibilityHidden(true)
                }
                if first.afterFlop == hero.id {
                    Circle().fill(Theme.afterFlopRing).frame(width: Metrics.heroDot, height: Metrics.heroDot)
                        .accessibilityHidden(true)
                }
            }
            Text("You").fontWeight(.semibold)
            Text(hero.positionName).foregroundStyle(Theme.primary)
            Text(format(hero.stack)).fontWeight(.semibold).monospacedDigit()
            if hero.isAllIn && !hero.isOut { Text("All-in").foregroundStyle(Theme.azure) }
            if hero.isOut {
                Text("Out").foregroundStyle(Theme.dim)
            } else if hero.folded {
                Text("Folded").foregroundStyle(Theme.dim)
            }
        }.font(Theme.font(Theme.TypeScale.small)).frame(width: Layout.playerLabelWidth)
            .position(x: Layout.seats[0].x * scaleX, y: Layout.seats[0].y * scaleY)
            .accessibilityElement(children: .combine)
    }

    /// Two rings round the felt, each starting bright at the seat that bets first and fading clockwise:
    /// amber for the round before the flop, teal for the rounds after it. The round in progress is bolder.
    @ViewBuilder private func orderRings(scaleX: CGFloat, scaleY: CGFloat) -> some View {
        if let first = display.firstToAct {
            ring(
                from: first.beforeFlop, color: Theme.beforeFlopRing, inset: Layout.beforeFlopRingInset,
                current: first.beforeFlopRound, scaleX: scaleX, scaleY: scaleY)
            ring(
                from: first.afterFlop, color: Theme.afterFlopRing, inset: Layout.afterFlopRingInset,
                current: !first.beforeFlopRound, scaleX: scaleX, scaleY: scaleY)
            legend(first).frame(width: Layout.legendWidth * scaleX, alignment: .leading)
                .position(x: Layout.legend.x * scaleX, y: Layout.legend.y * scaleY)
        }
    }

    private func ring(
        from seat: Int, color: Color, inset: CGFloat, current: Bool, scaleX: CGFloat, scaleY: CGFloat
    ) -> some View {
        let start = Layout.seats[seat == TableSettings.humanSeat ? 0 : seat]
        let angle =
            atan2(
                (start.y - Layout.feltCenter.y) * scaleY, (start.x - Layout.feltCenter.x) * scaleX) * 180 / .pi
        let width = (Layout.feltWidth - 2 * inset) * scaleX
        let height = (Layout.feltHeight - 2 * inset) * scaleY
        return RoundedRectangle(cornerRadius: width / 2)
            .stroke(
                AngularGradient(
                    colors: [color, color.opacity(Metrics.ringTail)], center: .center,
                    startAngle: .degrees(angle), endAngle: .degrees(angle + 360)),
                lineWidth: current ? Metrics.currentRing : Metrics.otherRing
            )
            .opacity(current ? 1 : Metrics.otherRingOpacity)
            .frame(width: width, height: height)
            .position(x: Layout.feltCenter.x * scaleX, y: Layout.feltCenter.y * scaleY)
            .accessibilityHidden(true)
    }

    private func legend(_ first: TableDisplay.FirstToAct) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            Text("Bets first").font(Theme.font(Theme.TypeScale.tiny, weight: .semibold)).foregroundStyle(
                Theme.secondaryText)
            legendLine("Before the flop", Theme.beforeFlopRing, current: first.beforeFlopRound)
            legendLine("After the flop", Theme.afterFlopRing, current: !first.beforeFlopRound)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(display.seats[first.beforeFlop].name) bets first before the flop; \(display.seats[first.afterFlop].name) bets first after it"
            )
    }

    private func legendLine(_ text: String, _ color: Color, current: Bool) -> some View {
        HStack(spacing: Theme.Space.small) {
            Capsule().fill(color).frame(width: Metrics.legendSwatch.width, height: Metrics.legendSwatch.height)
            Text(text).font(Theme.font(Theme.TypeScale.tiny, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? Theme.text : Theme.secondaryText).lineLimit(1).minimumScaleFactor(
                    Metrics.labelShrink)
        }
    }

    /// The seat box's outline in the ring colors when this seat bets first in either kind of round.
    @ViewBuilder private func firstToActOutline(_ seat: Int) -> some View {
        if let first = display.firstToAct {
            if first.beforeFlop == seat {
                RoundedRectangle(cornerRadius: Theme.Radius.seat + Metrics.outlineGap * 2)
                    .stroke(Theme.beforeFlopRing, lineWidth: Metrics.outlineWidth)
                    .padding(-Metrics.outlineGap * 2).opacity(first.beforeFlopRound ? 1 : Metrics.otherRingOpacity)
            }
            if first.afterFlop == seat {
                RoundedRectangle(cornerRadius: Theme.Radius.seat + Metrics.outlineGap)
                    .stroke(Theme.afterFlopRing, lineWidth: Metrics.outlineWidth)
                    .padding(-Metrics.outlineGap).opacity(first.beforeFlopRound ? Metrics.otherRingOpacity : 1)
            }
        }
    }

    private func seatStatus(_ seat: SessionSeat) -> String {
        if seat.isOut { return display.places[seat.id].map { "\(TournamentResult.ordinal($0)) place" } ?? "" }
        if seat.folded { return "Folded" }
        if seat.isAllIn { return "All-in" }
        return seat.personalityLabel
    }

}
