import Charts
import PokerCore
import SwiftUI

/// Long-term patterns from every hand ever played: the running average, where chips go, and the
/// habits that keep costing chips. Reads the lasting ledger, never the capped detailed history.
public struct PatternsView: View {
    private enum Layout {
        static let chartHeight: CGFloat = 150
        static let lineWidth: CGFloat = 2
        static let percentScale = 100.0
    }
    @Bindable private var store: HistoryStore
    @State private var table: TableKind?
    @State private var chosen = false
    private let practiceDrill: ((DrillKind) -> Void)?
    private let viewCostlyHands: ((CoachRule?) -> Void)?

    public init(
        store: HistoryStore, table: TableKind? = nil,
        practiceDrill: ((DrillKind) -> Void)? = nil,
        viewCostlyHands: ((CoachRule?) -> Void)? = nil
    ) {
        self.store = store
        _table = State(initialValue: table)
        _chosen = State(initialValue: table != nil)
        self.practiceDrill = practiceDrill
        self.viewCostlyHands = viewCostlyHands
    }

    private var tables: [TableKind] {
        let present = Set(store.ledger.compactMap(\.tableKind))
        return TableKind.allCases.filter(present.contains)
    }
    /// The Strongest table is shown first when there are hands there; that is where the leaks cost most.
    private var shownTable: TableKind? {
        if chosen { return table }
        return tables.contains(.strongest) ? .strongest : nil
    }
    private var patterns: PlayPatterns { store.patterns(for: shownTable) }

    public var body: some View {
        let patterns = patterns
        VStack(alignment: .leading, spacing: Theme.Space.page) {
            tablePicker
            if patterns.hands == 0 {
                Text("Hands you finish will build your patterns here.")
                    .font(Theme.font()).foregroundStyle(Theme.secondaryText)
            } else {
                headline(patterns)
                runningChart(patterns)
                pots(patterns)
                seatsPanel(patterns)
                opponentsPanel(patterns)
                preflopPanel(patterns)
                // The read is lifetime, whatever table is picked: the pros study every hand you play.
                ProsReadPanel(summary: ReadSummary(read: store.playerRead()), practice: practiceDrill)
                coachPanel(patterns)
            }
        }
    }

    private var tablePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.small) {
                chip("All tables", selected: shownTable == nil) {
                    table = nil
                    chosen = true
                }
                ForEach(tables, id: \.self) { kind in
                    chip(kind.rawValue, selected: shownTable == kind) {
                        table = kind
                        chosen = true
                    }
                }
            }
        }
    }
    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.font(Theme.TypeScale.small, weight: .semibold))
                .padding(.vertical, Theme.Space.medium).padding(.horizontal, Theme.Space.regular)
                .foregroundStyle(selected ? Theme.ink : Theme.text)
                .background(selected ? Theme.primary : Theme.secondaryButton, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Theme.secondaryBorder))
                .frame(minHeight: Theme.Size.touch)
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func headline(_ patterns: PlayPatterns) -> some View {
        panel {
            Text(scopeSentence(patterns)).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
            Text(Self.bbPer100Text(patterns.bbPer100)).font(Theme.number(Theme.TypeScale.number))
            Text(
                "\(Self.perHand(patterns.perHand)) · \(Self.chips(patterns.net)) over \(patterns.hands) \(patterns.hands == 1 ? "hand" : "hands")."
            ).font(Theme.font()).foregroundStyle(Theme.secondaryText)
            if let recent = patterns.recentBBPer100, let earlier = patterns.earlierBBPer100 {
                Text(
                    "Last \(PlayPatterns.averageWindow) hands: \(Self.bbPer100Text(recent)). Before that: \(Self.bbPer100Text(earlier))."
                ).font(Theme.font())
            }
        }
    }
    private func scopeSentence(_ patterns: PlayPatterns) -> String {
        let place = shownTable.map { "At the \($0.rawValue) table" } ?? "At every table"
        guard let first = patterns.firstDate else { return place }
        return "\(place), since \(first.formatted(date: .abbreviated, time: .omitted))"
    }

    private func runningChart(_ patterns: PlayPatterns) -> some View {
        panel {
            title("Running average")
            Chart {
                RuleMark(y: .value("Even", 0)).foregroundStyle(Theme.secondaryBorder)
                ForEach(patterns.running) { point in
                    LineMark(x: .value("Hand", point.index), y: .value("Chips a hand", point.value))
                        .foregroundStyle(Theme.primary).lineStyle(StrokeStyle(lineWidth: Layout.lineWidth))
                }
            }
            .chartXAxis { AxisMarks { AxisValueLabel().foregroundStyle(Theme.secondaryText) } }
            .chartYAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(Theme.divider)
                    AxisValueLabel().foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(height: Layout.chartHeight)
            .accessibilityLabel("Running average, chips won or lost per hand")
            caption(
                "Chips won or lost per hand, averaged over your last \(PlayPatterns.averageWindow) hands at each point. Above the line is winning."
            )
        }
    }

    private func pots(_ patterns: PlayPatterns) -> some View {
        panel {
            title("Where the chips go")
            row(
                "Small pots", detail: "\(patterns.smallPots.count) hands", value: Self.chips(patterns.smallPots.net))
            row(
                "Big pots", detail: "\(patterns.bigPots.count) hands, \(PlayPatterns.bigPotBigBlinds)+ big blinds",
                value: Self.chips(patterns.bigPots.net))
            if patterns.bigLossesToLaterSeat.count + patterns.bigLossesToEarlierSeat.count > 0 {
                divider
                Text("Big pots you lost").font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                row(
                    "To a player who acts after you", detail: "\(patterns.bigLossesToLaterSeat.count) hands",
                    value: Self.chips(patterns.bigLossesToLaterSeat.net))
                row(
                    "To a player who acts before you", detail: "\(patterns.bigLossesToEarlierSeat.count) hands",
                    value: Self.chips(patterns.bigLossesToEarlierSeat.net))
                caption(
                    "After the flop, the player who acts after you sees what you do first. Big pots against them are the hardest to play well."
                )
            }
        }
    }

    private func seatsPanel(_ patterns: PlayPatterns) -> some View {
        panel {
            title("By seat")
            ForEach(patterns.seats) { line in
                row(
                    line.position.rawValue, detail: "\(line.tally.count) hands",
                    value: line.tally.count == 0 ? "None yet" : Self.perHand(line.tally.perHand))
            }
        }
    }

    private func opponentsPanel(_ patterns: PlayPatterns) -> some View {
        panel {
            title("Who wins your chips")
            ForEach(patterns.opponents) { line in
                row(
                    line.name, detail: "won \(line.tally.count) \(line.tally.count == 1 ? "pot" : "pots")",
                    value: Self.chips(line.tally.net))
            }
            caption(
                shownTable == .strongest
                    ? "Your result in the hands each player won. At the Strongest table every opponent plays the same way, so the differences come from where they sit, a few big pots, and luck."
                    : "Your result in the hands each player won.")
        }
    }

    private func preflopPanel(_ patterns: PlayPatterns) -> some View {
        panel {
            title("Before the flop")
            if patterns.trackedHands == 0 {
                caption("Counting starts with your next hand: earlier hands were saved without your actions.")
            } else {
                Text("Raising when nobody has entered yet").font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                ForEach(patterns.openings) { line in
                    row(
                        line.position.rawValue,
                        detail: "standard play about \(Self.percent(line.standardShare))",
                        value: line.chances < PlayPatterns.minimumChances
                            ? "Not enough hands" : "You \(Self.percent(line.share))")
                }
                let facing = patterns.facingRaise
                if facing.chances >= PlayPatterns.minimumChances {
                    divider
                    Text("When someone raised before you").font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                    Text(
                        "You fold \(Self.percent(Double(facing.folded) / Double(facing.chances))), call \(Self.percent(Double(facing.called) / Double(facing.chances))), raise again \(Self.percent(Double(facing.raised) / Double(facing.chances)))."
                    ).font(Theme.font())
                }
                if patterns.showdowns > 0 {
                    divider
                    Text(
                        "You reached the showdown in \(patterns.showdowns) hands and won \(patterns.showdownWins)."
                    ).font(Theme.font())
                }
                caption("From \(patterns.trackedHands) hands with your actions recorded.")
            }
        }
    }

    private func coachPanel(_ patterns: PlayPatterns) -> some View {
        panel {
            title("Coach grades over time")
            if patterns.gradedDecisions == 0 {
                caption("Play with the coach on to see how your decisions change over time.")
            } else {
                Text(
                    "\(Self.percent(patterns.costlyShare)) of \(patterns.gradedDecisions) graded decisions were costly."
                ).font(Theme.font())
                Chart {
                    ForEach(patterns.costlyTrend) { point in
                        LineMark(
                            x: .value("Decision", point.index), y: .value("Costly", point.value * Layout.percentScale)
                        )
                        .foregroundStyle(Theme.azure).lineStyle(StrokeStyle(lineWidth: Layout.lineWidth))
                    }
                }
                .chartYScale(domain: 0...Layout.percentScale)
                .chartXAxis { AxisMarks { AxisValueLabel().foregroundStyle(Theme.secondaryText) } }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine().foregroundStyle(Theme.divider)
                        AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }.foregroundStyle(Theme.secondaryText)
                    }
                }
                .frame(height: Layout.chartHeight)
                .accessibilityLabel("Share of costly decisions over time")
                caption(
                    "Share of costly decisions among your last \(PlayPatterns.gradeWindow) graded decisions at each point. Lower is better."
                )
                if !patterns.leaks.isEmpty {
                    divider
                    Text("Lessons that cost the most").font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                    ForEach(patterns.leaks) { leak in
                        VStack(alignment: .leading, spacing: Theme.Space.tight) {
                            Text(leak.rule.title).font(Theme.font()).fixedSize(horizontal: false, vertical: true)
                            Text(
                                "\(leak.costly) of \(max(leak.costly, leak.opportunities)) costly (\(Self.percent(leak.costlyRate)))"
                                    + (leak.totalEVLossBB >= 0.1
                                        ? String(format: " · -%.1f BB", leak.totalEVLossBB) : "")
                                    + (leak.trend.map { " · \($0.rawValue)" } ?? "")
                            ).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(
                                leak.trend == .improving ? Theme.azure : Theme.secondaryText)
                            if practiceDrill != nil || viewCostlyHands != nil {
                                HStack(spacing: Theme.Space.regular) {
                                    if let practiceDrill {
                                        Button {
                                            practiceDrill(DrillKind.recommended(for: leak.rule))
                                        } label: {
                                            Label("Practice this leak", systemImage: "graduationcap")
                                                .font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                                                .foregroundStyle(Theme.primary).frame(minHeight: Theme.Size.touch)
                                        }.buttonStyle(.plain)
                                    }
                                    if let viewCostlyHands {
                                        Button {
                                            viewCostlyHands(leak.rule)
                                        } label: {
                                            Label("View costly hands", systemImage: "clock")
                                                .font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                                                .foregroundStyle(Theme.azure).frame(minHeight: Theme.Size.touch)
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }.accessibilityElement(children: .contain)
                    }
                    caption(
                        "A trend compares your last \(PlayPatterns.trendWindow) graded decisions with the ones before; it shows once there are enough of both."
                    )
                }
            }
        }
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.regular, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
    private func title(_ text: String) -> some View {
        Text(text).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
    }
    private func caption(_ text: String) -> some View {
        Text(text).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
    private var divider: some View { Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline) }
    private func row(_ label: String, detail: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
            VStack(alignment: .leading, spacing: Theme.Space.micro) {
                Text(label).font(Theme.font())
                Text(detail).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(value).font(Theme.font(Theme.TypeScale.body, weight: .semibold)).multilineTextAlignment(.trailing)
        }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }

    static func chips(_ net: Int) -> String {
        if net > 0 { return "Up \(net.formatted())" }
        if net < 0 { return "Down \(net.magnitude.formatted())" }
        return "Even"
    }
    static func perHand(_ value: Double) -> String {
        let shown = value.formatted(.number.precision(.fractionLength(1)))
        if shown == "0.0" || shown == "-0.0" { return "Even" }
        return value > 0 ? "Up \(shown) chips a hand" : "Down \(shown.dropFirst()) chips a hand"
    }
    static func bbPer100Text(_ value: Double) -> String {
        let shown = String(format: "%.1f", abs(value))
        if shown == "0.0" { return "0.0 BB/100" }
        return (value > 0 ? "+" : "-") + "\(shown) BB/100"
    }
    static func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(0)))
    }
}
