import PokerCore
import SwiftUI

/// Filter criteria for browsing saved hands in History.
public struct HistoryFilter: Equatable, Sendable {
    public var verdict: StoredVerdict?
    public var rule: CoachRule?
    public var habit: CoachHabit?
    public var position: Position?
    public var bigPotsOnly = false
    public var isActive: Bool {
        verdict != nil || rule != nil || habit != nil || position != nil || bigPotsOnly
    }
    public init(
        verdict: StoredVerdict? = nil, rule: CoachRule? = nil, habit: CoachHabit? = nil,
        position: Position? = nil, bigPotsOnly: Bool = false
    ) {
        self.verdict = verdict
        self.rule = rule
        self.habit = habit
        self.position = position
        self.bigPotsOnly = bigPotsOnly
    }
    public func matches(_ hand: HandRecord) -> Bool {
        if let verdict, !hand.decisions.contains(where: { $0.verdict == verdict }) { return false }
        if let rule, !hand.decisions.contains(where: { $0.rule == rule }) { return false }
        if let habit, !hand.decisions.contains(where: { $0.rule?.habit == habit }) { return false }
        if let position, hand.position != position { return false }
        if bigPotsOnly {
            let threshold = PlayPatterns.bigPotBigBlinds * (hand.bigBlind ?? TableSettings.bigBlind)
            if abs(hand.netChips) * 2 < threshold { return false }
        }
        return true
    }
}

/// Finished hands, grouped by local day, with plain totals and read-only coach feedback.
public struct HistoryView: View {
    @Bindable private var store: HistoryStore
    @State private var selectedHand: HandRecord?
    @State private var confirmClear = false
    @State private var shownNotice: String?
    @State private var page: Page
    @State private var filter = HistoryFilter()
    /// Hands lists the newest hands with the coach's feedback; Patterns reads every hand ever played.
    public enum Page: String, CaseIterable, Sendable {
        case hands = "Hands"
        case patterns = "Patterns"
    }
    private let calendar: Calendar
    private let now: Date
    private let practiceDrill: ((DrillKind) -> Void)?

    public init(
        store: HistoryStore, calendar: Calendar = .current, now: Date = Date(), page: Page = .hands,
        practiceDrill: ((DrillKind) -> Void)? = nil
    ) {
        self.store = store
        _page = State(initialValue: page)
        self.calendar = calendar
        self.now = now
        self.practiceDrill = practiceDrill
    }
    private var summary: HistorySummary { store.summary }
    private var filteredRecords: [HandRecord] {
        filter.isActive ? store.records.filter(filter.matches) : store.records
    }
    private var days: [Date] { Set(filteredRecords.map { calendar.startOfDay(for: $0.date) }).sorted(by: >) }

    public var body: some View {
        VStack(spacing: Theme.Space.regular) {
            notice
            historyContent
        }.background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary).buttonStyle(.plain)
            .sheet(item: $selectedHand) { hand in
                let ledger = store.ledger.first { $0.id == hand.id }
                CoachView(hand: hand, ledger: ledger) { selectedHand = nil }
            }
            .confirmationDialog("Clear history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button(
                    "Delete \(clearCount) \(clearCount == 1 ? "hand" : "hands")", role: .destructive
                ) {
                    store.clear()
                    shownNotice = store.takeNotice()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "All \(clearCount) \(clearCount == 1 ? "hand will" : "hands will") be deleted, including your long-term patterns. This cannot be undone. \(Bankroll.resetSentence)"
                )
            }
            .onAppear { if let notice = store.takeNotice() { shownNotice = notice } }
            .onChange(of: store.notice) { _, notice in
                if notice != nil { shownNotice = store.takeNotice() }
            }
    }
    private var clearCount: Int { max(store.records.count, store.ledger.count) }
    private var pagePicker: some View {
        HStack(spacing: Theme.Space.none) {
            ForEach(Page.allCases, id: \.self) { value in
                Button {
                    page = value
                } label: {
                    Text(value.rawValue).font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.touch)
                        .foregroundStyle(page == value ? Theme.ink : Theme.text)
                        .background(page == value ? Theme.primary : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }.accessibilityAddTraits(page == value ? .isSelected : [])
            }
        }.padding(Theme.Space.tight).background(Theme.secondaryButton, in: Capsule())
            .overlay(Capsule().stroke(Theme.secondaryBorder))
    }
    private var summaryPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Space.regular) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(summary.handsPlayed) \(summary.handsPlayed == 1 ? "hand played" : "hands played")")
                    .font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
                Spacer(minLength: Theme.Space.small)
                Text(summary.netLabel).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
            }
            Text(Bankroll(lifetimeNetChips: store.lifetimeNetChips).label)
                .font(Theme.font()).foregroundStyle(Theme.secondaryText)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.small) { summaryTags }
                VStack(alignment: .leading, spacing: Theme.Space.small) { summaryTags }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
    private var habitsPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Space.regular) {
            Text("Your habits").font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
            if summary.hasEnoughDecisions {
                ForEach(summary.habits, id: \.habit) { score in
                    VStack(spacing: Theme.Space.small) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
                            Text(score.habit.title).font(Theme.font())
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(score.countLabel).font(Theme.font(Theme.TypeScale.small))
                                .foregroundStyle(Theme.secondaryText).multilineTextAlignment(.trailing)
                        }.fixedSize(horizontal: false, vertical: true)
                        if score.hasEnoughDecisions {
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.divider)
                                    Capsule().fill(Theme.timer).frame(width: geometry.size.width * score.soundShare)
                                }
                            }.frame(height: Theme.Size.timerHeight)
                        }
                    }.accessibilityElement(children: .ignore).accessibilityLabel(score.spokenLabel)
                }
            }
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text(summary.habitMessage)
                    .font(
                        Theme.font(
                            summary.focus == nil ? Theme.TypeScale.body : Theme.TypeScale.subtitle,
                            weight: summary.focus == nil ? .regular : .semibold))
                if let rule = summary.focus?.topCostlyRule {
                    Text(rule.title).font(Theme.font()).foregroundStyle(Theme.secondaryText)
                }
            }.fixedSize(horizontal: false, vertical: true)
            if let focus = summary.focus {
                HStack(spacing: Theme.Space.regular) {
                    if let practiceDrill {
                        let target =
                            focus.topCostlyRule.map(DrillKind.recommended(for:))
                            ?? DrillKind.recommended(for: focus.habit)
                        Button {
                            practiceDrill(target)
                        } label: {
                            Label("Practice this leak", systemImage: "graduationcap")
                                .font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                                .foregroundStyle(Theme.primary).frame(minHeight: Theme.Size.touch)
                        }.buttonStyle(.plain)
                    }
                    Button {
                        filter = HistoryFilter(
                            verdict: .costly, rule: focus.topCostlyRule,
                            habit: focus.topCostlyRule == nil ? focus.habit : nil)
                    } label: {
                        Label("View costly hands", systemImage: "line.3.horizontal.decrease.circle")
                            .font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                            .foregroundStyle(Theme.azure).frame(minHeight: Theme.Size.touch)
                    }.buttonStyle(.plain)
                }
            }
            Text(HistorySummary.habitCaption).font(Theme.font(Theme.TypeScale.caption))
                .foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
    private var summaryTags: some View {
        ForEach(StoredVerdict.allCases, id: \.self) { verdict in
            VerdictTag(verdict: verdict, count: summary.count(verdict))
        }
    }
    private func dayLabel(_ day: Date) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        let previousDayOffset = -1
        if let yesterday = calendar.date(byAdding: .day, value: previousDayOffset, to: now),
            calendar.isDate(day, inSameDayAs: yesterday)
        {
            return "Yesterday"
        }
        return day.formatted(
            Date.FormatStyle(date: .long, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
    }
    private func rowVerdicts(_ hand: HandRecord) -> [StoredVerdict] {
        let emphasized: [StoredVerdict] = [.costly, .wellPlayed]
        let present = emphasized.filter { verdict in hand.decisions.contains { $0.verdict == verdict } }
        return present.isEmpty && !hand.decisions.isEmpty ? [.reasonable] : present
    }
    private func handRow(_ hand: HandRecord) -> some View {
        Button {
            selectedHand = hand
        } label: {
            HStack(spacing: Theme.Space.regular) {
                HStack(spacing: Theme.Space.tight) {
                    ForEach(hand.cards, id: \.self) { PlayingCard(card: $0, size: .mini) }
                }
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Text(hand.position.rawValue + (hand.isTournament ? " · Tournament" : ""))
                        .font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                    Text(hand.netLabel).font(Theme.font()).foregroundStyle(Theme.secondaryText)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: Theme.Space.tight) {
                    ForEach(rowVerdicts(hand), id: \.self) { verdict in
                        VerdictTag(verdict: verdict, count: hand.decisions.filter { $0.verdict == verdict }.count)
                    }
                }
            }.frame(minHeight: Theme.Size.touch).padding(.vertical, Theme.Space.optionRow).contentShape(Rectangle())
        }.accessibilityLabel(hand.spokenLabel).accessibilityHint("Open hand and decisions")
    }
    @ViewBuilder private var notice: some View {
        if let shownNotice {
            Text(shownNotice).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.Space.page)
                .padding(.top, Theme.Space.page)
        }
    }

    private var historyContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.page) {
                Text("History").font(Theme.number(Theme.TypeScale.title))
                pagePicker
                if page == .patterns {
                    PatternsView(
                        store: store,
                        practiceDrill: practiceDrill,
                        viewCostlyHands: { rule in
                            filter = HistoryFilter(verdict: .costly, rule: rule)
                            page = .hands
                        })
                } else {
                    handsPage
                }
            }.padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.large).padding(
                .bottom, Theme.Space.page)
        }
    }

    @ViewBuilder private var handsPage: some View {
        summaryPanel
        habitsPanel
        if !store.records.isEmpty { filterBar }
        handDays
        if store.records.isEmpty {
            Text("Hands you finish will appear here.")
                .font(Theme.font()).foregroundStyle(Theme.secondaryText)
        } else if filteredRecords.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text("No saved hands match this filter.")
                    .font(Theme.font()).foregroundStyle(Theme.secondaryText)
                Button("Show all hands") { filter = HistoryFilter() }
                    .font(Theme.font(Theme.TypeScale.small, weight: .semibold))
                    .foregroundStyle(Theme.primary).frame(minHeight: Theme.Size.touch)
            }
        } else {
            Button("Clear history") { confirmClear = true }
                .font(Theme.font(Theme.TypeScale.body, weight: .medium)).foregroundStyle(
                    Theme.secondaryText
                )
                .frame(maxWidth: .infinity, minHeight: Theme.Size.touch)
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.small) {
                    filterChip("All", selected: !filter.isActive) { filter = HistoryFilter() }
                    filterChip("Costly", selected: filter.verdict == .costly && filter.rule == nil) {
                        filter.verdict = filter.verdict == .costly ? nil : .costly
                        filter.rule = nil
                    }
                    filterChip("Well played", selected: filter.verdict == .wellPlayed) {
                        filter.verdict = filter.verdict == .wellPlayed ? nil : .wellPlayed
                        filter.rule = nil
                    }
                    filterChip("Big pots", selected: filter.bigPotsOnly) {
                        filter.bigPotsOnly.toggle()
                    }
                    ForEach([Position.button, .cutoff, .bigBlind, .underTheGun], id: \.self) { pos in
                        filterChip(pos.rawValue, selected: filter.position == pos) {
                            filter.position = filter.position == pos ? nil : pos
                        }
                    }
                }
            }
            if let rule = filter.rule {
                HStack(spacing: Theme.Space.small) {
                    Text("Filtered to: \(rule.title)").font(Theme.font(Theme.TypeScale.caption))
                        .foregroundStyle(Theme.azure).lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Clear") { filter = HistoryFilter() }
                        .font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                        .foregroundStyle(Theme.primary).frame(minHeight: Theme.Size.touch)
                }
            }
        }
    }

    private func filterChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
                .padding(.vertical, Theme.Space.small).padding(.horizontal, Theme.Space.regular)
                .foregroundStyle(selected ? Theme.ink : Theme.text)
                .background(selected ? Theme.primary : Theme.secondaryButton, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Theme.secondaryBorder))
                .frame(minHeight: Theme.Size.touch)
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var handDays: some View {
        ForEach(days, id: \.self) { day in
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                Text(dayLabel(day)).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                VStack(spacing: Theme.Space.none) {
                    let hands = filteredRecords.filter { calendar.isDate($0.date, inSameDayAs: day) }
                    ForEach(hands) { hand in
                        handRow(hand)
                        if hand.id != hands.last?.id {
                            Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
                        }
                    }
                }.padding(.horizontal, Theme.Space.panel)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            }
        }
    }

}
