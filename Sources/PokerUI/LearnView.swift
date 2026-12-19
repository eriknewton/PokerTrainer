import PokerCore
import SwiftUI

/// The Learn landing menu and local navigation, preserving the original chart's content.
public struct LearnView: View {
    let lastHand: [Card]
    let historyStore: HistoryStore?
    let endgame: (any EndgameEngine)?
    @Binding var requestedDrill: DrillKind?
    @State private var progress: DrillProgress
    @State private var showChart = false
    @State private var showRules = false
    @State private var showTournaments = false
    @State private var visit: DrillVisit?
    @State private var confirmReset = false
    public init(
        lastHand: [Card] = [], historyStore: HistoryStore? = nil, endgame: (any EndgameEngine)? = nil,
        requestedDrill: Binding<DrillKind?> = .constant(nil)
    ) {
        self.lastHand = lastHand
        self.historyStore = historyStore
        self.endgame = endgame
        _requestedDrill = requestedDrill
        _progress = State(initialValue: DrillProgress())
    }
    init(
        lastHand: [Card] = [], progress: DrillProgress, historyStore: HistoryStore? = nil,
        endgame: (any EndgameEngine)? = nil, requestedDrill: Binding<DrillKind?> = .constant(nil)
    ) {
        self.lastHand = lastHand
        self.historyStore = historyStore
        self.endgame = endgame
        _requestedDrill = requestedDrill
        _progress = State(initialValue: progress)
    }
    public var body: some View {
        Group {
            if showRules {
                RulesOfThumbView { showRules = false }
            } else if showTournaments {
                TournamentGuideView { showTournaments = false }
            } else if showChart {
                VStack(spacing: Theme.Space.none) {
                    LearnBackBar { showChart = false }
                    StartingHandsView(lastHand: lastHand)
                }
            } else if let visit {
                DrillView(visit: visit) { self.visit = nil }
            } else {
                menu
            }
        }.background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary).buttonStyle(.plain)
            .onAppear { openRequestedDrillIfNeeded() }
            .onChange(of: requestedDrill) { _, _ in openRequestedDrillIfNeeded() }
    }
    private func openRequestedDrillIfNeeded() {
        guard let kind = requestedDrill else { return }
        requestedDrill = nil
        startDrill(kind)
    }
    private func startDrill(_ kind: DrillKind) {
        visit = DrillVisit(
            kind: kind, progress: progress,
            mistakeHands: historyStore?.records ?? [], endgame: endgame)
    }
    private var recommendedDrill: (kind: DrillKind, reason: String)? {
        if let historyStore {
            let summary = historyStore.summary
            if let rule = summary.focus?.topCostlyRule {
                return (DrillKind.recommended(for: rule), "Matches your top leak: \(rule.title)")
            }
            if let focus = summary.focus {
                return (DrillKind.recommended(for: focus.habit), "Matches your focus area: \(focus.habit.title)")
            }
        }
        if let due = progress.dueDrills().first {
            return (due, "Due for a quick refresher to keep this skill sharp.")
        }
        return nil
    }
    private var menu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.page) {
                Text("Learn").font(Theme.number(Theme.TypeScale.title))
                if let recommendation = recommendedDrill {
                    Button {
                        startDrill(recommendation.kind)
                    } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.small) {
                            Text("RECOMMENDED NEXT").font(Theme.font(Theme.TypeScale.tiny, weight: .semibold))
                                .tracking(Theme.Space.coachTracking).foregroundStyle(Theme.azure)
                            Text(recommendation.kind.title)
                                .font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
                            Text(recommendation.reason).font(Theme.font(Theme.TypeScale.small))
                                .foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.panel).stroke(
                                    Theme.active, lineWidth: Theme.Space.hairline))
                    }.buttonStyle(.plain)
                }
                VStack(spacing: Theme.Space.none) {
                    menuRow("Starting hands", subtitle: "Which hands to raise from each seat.") { showChart = true }
                    ForEach(DrillKind.allCases, id: \.self) { kind in
                        Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
                        let status = progress[kind]
                        let badge: String? =
                            status.isDue()
                            ? "Due" : status.answered > 0 ? status.masteryLabel : nil
                        menuRow(kind.title, subtitle: kind.subtitle, badge: badge) {
                            startDrill(kind)
                        }
                    }
                    Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
                    menuRow("Rules of thumb", subtitle: "The short rules the coach uses.") { showRules = true }
                    Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
                    menuRow(TournamentGuideView.title, subtitle: TournamentGuideView.subtitle) {
                        showTournaments = true
                    }
                }.padding(.horizontal, Theme.Space.panel)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                ForEach(DrillKind.allCases, id: \.self) { kind in
                    if progress[kind].answered > 0 {
                        Text("\(kind.title): \(progress[kind].label) correct · \(progress[kind].masteryLabel)")
                            .font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
                    }
                }
                Button("Reset drill progress") { confirmReset = true }
                    .font(Theme.font(Theme.TypeScale.body, weight: .medium)).foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.touch)
            }.padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.large).padding(.bottom, Theme.Space.page)
        }.confirmationDialog("Reset drill progress?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset progress", role: .destructive) { progress.reset() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The answered counts, streaks, and review schedules for all drills will return to zero.")
        }
    }
    private func menuRow(_ title: String, subtitle: String, badge: String? = nil, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            HStack(spacing: Theme.Space.regular) {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    HStack(spacing: Theme.Space.small) {
                        Text(title).font(Theme.font(Theme.TypeScale.row, weight: .semibold))
                        if let badge {
                            Text(badge).font(Theme.font(Theme.TypeScale.tiny, weight: .semibold))
                                .foregroundStyle(badge == "Due" ? Theme.ink : Theme.azure)
                                .padding(.horizontal, Theme.Space.small).padding(.vertical, Theme.Space.micro)
                                .background(
                                    badge == "Due" ? Theme.primary : Theme.secondaryButton, in: Capsule())
                        }
                    }
                    Text(subtitle).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(
                    Theme.secondaryText)
            }.frame(minHeight: Theme.Size.row).padding(.vertical, Theme.Space.small).contentShape(Rectangle())
        }
    }
}

/// The coach's full rule library, grouped by the habit each rule teaches.
public struct RulesOfThumbView: View {
    let back: () -> Void
    public init(back: @escaping () -> Void) { self.back = back }
    public var body: some View {
        VStack(spacing: Theme.Space.none) {
            LearnBackBar(back: back)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.page) {
                    Text("Rules of thumb").font(Theme.number(Theme.TypeScale.title))
                    ForEach(CoachHabit.allCases, id: \.self) { habit in
                        Text(habit.title).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
                        ForEach(CoachRule.allCases.filter { $0.habit == habit }) { rule in
                            ruleCard(title: rule.title, detail: rule.detail)
                        }
                    }
                    Text("Away from the cards").font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
                    ForEach(AwayFromCardsRule.allCases, id: \.self) { rule in
                        ruleCard(title: rule.title, detail: rule.detail)
                    }
                }.padding(Theme.Space.page)
            }
        }.background(Theme.background).foregroundStyle(Theme.text)
    }
    private func ruleCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            Text(title).font(Theme.font(Theme.TypeScale.row, weight: .semibold))
            Text(detail).font(Theme.font()).foregroundStyle(Theme.secondaryText)
        }.fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
}

/// Off-table reminders, separate from the rules attached to coach-rated decisions.
enum AwayFromCardsRule: CaseIterable {
    case reserve, stopAfterLosses
    var title: String {
        switch self {
        case .reserve: "Keep \(Bankroll.comfortableBuyIns) or more buy-ins for the game you play."
        case .stopAfterLosses: "Down three buy-ins: stop for the day."
        }
    }
    var detail: String {
        switch self {
        case .reserve:
            "Results swing even when you play well. A deep reserve lets you keep playing your normal game through a bad run."
        case .stopAfterLosses:
            "After heavy losses most players start chasing. Stopping costs nothing; the game will be there tomorrow."
        }
    }
}
