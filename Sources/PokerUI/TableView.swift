import PokerCore
import SwiftUI

/// Live table controls, decision timer, call advice, showdown, and leave confirmation.
public struct TableView: View {
    @Bindable var session: GameSession
    let leave: () -> Void
    /// Starts a fresh tournament with the same settings, offered when one ends.
    let newTournament: (() -> Void)?
    @State private var confirmLeave = false
    @State private var showHint = false
    @State private var showSizing = false
    @State private var showChart = false
    @State private var selectedAmount: Int?
    @State private var whatIf: StoredDecision?
    @State private var showChat = false
    @State private var showMoves = false
    @State private var showActionLog = false
    @State private var actionHapticTick = 0
    @State private var chat = CoachChat()
    @State private var footerHeight: CGFloat = Metrics.mainFooter
    @Environment(\.scenePhase) private var scenePhase
    public init(session: GameSession, leave: @escaping () -> Void, newTournament: (() -> Void)? = nil) {
        self.session = session
        self.leave = leave
        self.newTournament = newTournament
    }
    public var body: some View {
        GeometryReader { geometry in
            tableContent(height: geometry.size.height)
        }.background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary).buttonStyle(.plain)
            .confirmationDialog("Leave this table?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave table", role: .destructive) {
                    session.stop()
                    leave()
                }
                Button("Keep playing", role: .cancel) {}
            } message: {
                Text("Your current table and its play chips will be cleared.")
            }
            .alert("Hint", isPresented: $showHint) {
                Button("Got it", role: .cancel) {}
            } message: {
                Text(session.hint)
            }
            .sheet(isPresented: $showChart, onDismiss: { session.closeChart() }) {
                TableChartSheet(model: session.chartModel) { showChart = false }
            }
            .sheet(isPresented: $showSizing, onDismiss: { session.resumeTimer(for: .sizing) }) {
                BetSizeSheet(session: session, initialAmount: selectedAmount)
            }
            .sheet(isPresented: $showActionLog) {
                actionLogSheet
            }
            .onChange(of: showSizing) { _, shown in
                if shown { session.pauseTimer(for: .sizing) } else { session.resumeTimer(for: .sizing) }
            }
            .onChange(of: showHint) { _, shown in
                if shown { session.pauseTimer(for: .hint) } else { session.resumeTimer(for: .hint) }
            }
            .onChange(of: confirmLeave) { _, shown in
                if shown { session.pauseTimer(for: .leave) } else { session.resumeTimer(for: .leave) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    session.resumeTimer(for: .background)
                } else {
                    session.pauseTimer(for: .background)
                }
            }
            .sheet(isPresented: $showMoves) {
                ProMovesView(notes: session.handTactics, read: session.proRead) { showMoves = false }
            }
            .sheet(isPresented: $showChat, onDismiss: { session.closeChart() }) {
                CoachChatView(
                    chat: chat, table: { session.tableBrief },
                    depth: session.settings.coachDepth, model: session.settings.coachModel,
                    onDepthChange: { session.setCoachDepth($0) },
                    onModelChange: { session.setCoachModel($0) },
                    offlineAnswer: { CoachChat.offlineAnswer(for: $0, session: session) }
                ) { showChat = false }
            }
            .sheet(item: $whatIf, onDismiss: { session.closeChart() }) { detail in
                WhatIfSheet(detail: detail) { whatIf = nil }
            }
            .sheet(
                isPresented: Binding(
                    get: { session.reviewPresented && !session.chartPresented },
                    set: { if !$0 && !session.chartPresented { Task { await session.continueAfterReview() } } })
            ) {
                coachSheet
            }
            .onChange(of: session.isHumanTurn) { _, isTurn in
                selectedAmount = nil
                showSizing = false
                whatIf = nil
                if isTurn {
                    #if os(iOS)
                        AccessibilityNotification.Announcement("Your turn to act.").post()
                    #endif
                }
            }
            .onChange(of: session.isComplete) { _, complete in
                if complete, !session.result.isEmpty {
                    #if os(iOS)
                        AccessibilityNotification.Announcement(session.result).post()
                    #endif
                }
            }
            #if os(iOS)
                .sensoryFeedback(.selection, trigger: session.isHumanTurn)
                .sensoryFeedback(.impact(weight: .light), trigger: actionHapticTick)
            #endif
    }
    private var header: some View {
        HStack {
            Button {
                confirmLeave = true
            } label: {
                Image(systemName: "chevron.left").frame(width: Theme.Size.touch, height: Theme.Size.touch)
            }
            .accessibilityLabel("Leave table").foregroundStyle(Theme.secondaryText)
            Spacer()
            VStack(spacing: Theme.Space.hairline) {
                // A tournament leads with its blinds, which rise; the level line says when.
                Text(session.isTournament ? blinds : "Hand \(session.handNumber)")
                    .font(Theme.font(Theme.TypeScale.body, weight: .semibold))
                Text(session.isTournament ? session.levelLine : blinds).font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText)
            }.lineLimit(1).minimumScaleFactor(Metrics.headerShrink)
            Spacer()
            if session.coachLevel != .off {
                Button {
                    showHint = true
                } label: {
                    Label("Hint", systemImage: "lightbulb").font(Theme.font(Theme.TypeScale.body, weight: .medium))
                        .frame(minWidth: Theme.Size.touch, minHeight: Theme.Size.touch)
                }
            } else {
                // On request: the coach has been watching; this shows its advice now, or after the hand its review.
                Button {
                    if session.isComplete, !session.handReview.isEmpty {
                        session.openHandReview()
                    } else if !session.revealCoach() {
                        showHint = true
                    }
                } label: {
                    Label("Coach", systemImage: "lightbulb").font(Theme.font(Theme.TypeScale.body, weight: .medium))
                        .frame(minWidth: Theme.Size.touch, minHeight: Theme.Size.touch)
                }.disabled(session.handNumber == 0)
            }
            Button {
                openChat()
            } label: {
                Image(systemName: "bubble.left.and.text.bubble.right").font(
                    Theme.font(Theme.TypeScale.body, weight: .medium)
                ).frame(width: Theme.Size.touch, height: Theme.Size.touch)
            }.accessibilityLabel("Ask the coach").disabled(session.handNumber == 0)
            Button {
                session.openChart()
                showChart = session.chartPresented
            } label: {
                Image(systemName: "square.grid.3x3").font(Theme.font(Theme.TypeScale.body, weight: .medium))
                    .frame(width: Theme.Size.touch, height: Theme.Size.touch)
            }.accessibilityLabel("Starting-hand chart")
                .disabled(session.handNumber == 0)
        }.padding(.horizontal, Theme.Space.medium).frame(height: Theme.Size.header)
    }
    @ViewBuilder private var footer: some View {
        VStack(spacing: Theme.Space.regular) {
            if let error = session.errorMessage { Text(error).font(Theme.font()).foregroundStyle(Theme.azure) }
            if session.isComplete {
                completedHand
            } else if session.isHumanTurn, let legal = session.humanLegalActions {
                humanControls(legal)
            } else {
                HStack(spacing: Theme.Space.regular) {
                    Text(session.actingSeat.map { "\(session.seats[$0].name)'s turn" } ?? "Dealing the next cards")
                        .font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
                    if session.seats.indices.contains(TableSettings.humanSeat),
                        session.seats[TableSettings.humanSeat].folded, !session.fastForward
                    {
                        Spacer(minLength: Theme.Space.small)
                        Button {
                            session.skipToNextHand()
                        } label: {
                            Label("Skip to next hand", systemImage: "forward.fill")
                                .font(Theme.font(Theme.TypeScale.small, weight: .semibold))
                                .foregroundStyle(Theme.primary)
                                .padding(.horizontal, Theme.Space.regular).padding(.vertical, Theme.Space.small)
                                .background(Theme.surface, in: Capsule())
                                .overlay(Capsule().stroke(Theme.secondaryBorder))
                                .frame(minHeight: Theme.Size.touch)
                        }.buttonStyle(.plain)
                    }
                }.frame(minHeight: Theme.Size.button)
            }
        }
    }
    private func play(_ action: PlayerAction) {
        actionHapticTick += 1
        Task { await session.act(action) }
    }
    /// Each hand starts a new conversation, so old hands never crowd the coach's picture of this one.
    private func openChat() {
        session.openChart()
        guard session.chartPresented else { return }
        if chat.handNumber != session.handNumber {
            chat.reset()
            chat.handNumber = session.handNumber
        }
        showChat = true
    }
    /// The timer pauses while the coach sheet is open, the same way it does for the chart.
    private func openWhatIf(_ detail: StoredDecision) {
        session.openChart()
        guard session.chartPresented else { return }
        whatIf = detail
    }
    private func sizeChoice(_ choice: BetChoice) -> some View {
        let defaultAmount = session.betChoices.dropFirst().first?.amount ?? session.betChoices.first?.amount
        return Button {
            selectedAmount = choice.amount
        } label: {
            choiceLabel(
                choice.label, session.formatChips(choice.amount),
                selected: (selectedAmount ?? defaultAmount) == choice.amount)
        }.buttonStyle(.plain).accessibilityLabel("\(choice.label), \(session.formatChips(choice.amount))")
    }
    private func choiceLabel(_ title: String, _ value: String, selected: Bool) -> some View {
        SizeChoiceLabel(title: title, value: value, selected: selected)
    }
    private enum Metrics {
        static let tableHeight: CGFloat = 515
        /// Below this the seats begin to crowd the board; smaller screens scroll instead.
        static let minimumTableHeight: CGFloat = 375
        /// Compact height of the action ticker + BB/mute utility bar above the felt.
        static let utilityBarHeight: CGFloat = 34
        /// First guess at the controls' height, replaced by the measured height after layout.
        static let mainFooter: CGFloat = 180
        /// The header's middle lines may shrink this far before truncating, beside four buttons.
        static let headerShrink = 0.8
    }
    private var blinds: String { "Blinds \(session.smallBlind) / \(session.bigBlind)" }
    private func tableContent(height: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                tableUtilityBar
                TableCanvas(display: TableDisplay(session: session))
                    .frame(
                        height: max(
                            Metrics.minimumTableHeight,
                            min(
                                Metrics.tableHeight,
                                height - footerHeight - Theme.Size.header - Metrics.utilityBarHeight
                                    - Theme.Space.regular)))
                Spacer(minLength: Theme.Space.regular)
                // The table takes whatever height the controls leave, so the buttons never need scrolling.
                footer.padding(.horizontal, Theme.Space.page).padding(.bottom, Theme.Space.regular)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        footerHeight = $0
                    }
            }.frame(minHeight: height)
        }
    }

    private var tableUtilityBar: some View {
        HStack(spacing: Theme.Space.small) {
            Button {
                showActionLog = true
            } label: {
                HStack(spacing: Theme.Space.tight) {
                    Image(systemName: "list.bullet").foregroundStyle(Theme.dim)
                    Text(session.latestActionSummary ?? "Hand \(session.handNumber) · Waiting for action")
                        .lineLimit(1).truncationMode(.tail)
                }
                .font(Theme.font(Theme.TypeScale.tiny)).foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: Theme.Size.touch)
            }.buttonStyle(.plain).disabled(session.handNumber == 0)
                .accessibilityLabel("Action log. \(session.latestActionSummary ?? "No actions yet")")
            Button {
                session.toggleStacksInBigBlinds()
            } label: {
                Text(session.settings.showStacksInBigBlinds ? "BB" : "Chips")
                    .font(Theme.font(Theme.TypeScale.tiny, weight: .semibold))
                    .foregroundStyle(session.settings.showStacksInBigBlinds ? Theme.ink : Theme.secondaryText)
                    .padding(.horizontal, Theme.Space.medium).padding(.vertical, Theme.Space.tight)
                    .background(
                        session.settings.showStacksInBigBlinds ? Theme.primary : Theme.surface, in: Capsule()
                    )
                    .frame(minHeight: Theme.Size.touch)
            }.buttonStyle(.plain).accessibilityLabel(
                session.settings.showStacksInBigBlinds
                    ? "Showing big blinds. Switch to chips" : "Showing chips. Switch to big blinds")
            Button {
                session.toggleMute()
            } label: {
                Image(systemName: session.isMuted ? "speaker.slash" : "speaker.wave.2")
                    .font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(session.isMuted ? Theme.dim : Theme.secondaryText)
                    .frame(width: Theme.Size.touch, height: Theme.Size.touch)
            }.buttonStyle(.plain).accessibilityLabel(session.isMuted ? "Unmute sounds" : "Mute sounds")
        }.frame(height: Metrics.utilityBarHeight).padding(.horizontal, Theme.Space.page)
    }

    private var actionLogSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.page) {
                    let groups = session.streetActionLog
                    if groups.isEmpty {
                        Text("Actions in this hand will appear here as players act.")
                            .font(Theme.font()).foregroundStyle(Theme.secondaryText)
                    } else {
                        ForEach(groups, id: \.street) { group in
                            VStack(alignment: .leading, spacing: Theme.Space.small) {
                                SectionLabel(text: group.street)
                                VStack(alignment: .leading, spacing: Theme.Space.small) {
                                    ForEach(Array(group.entries.enumerated()), id: \.offset) { _, entry in
                                        Text(entry).font(Theme.font(Theme.TypeScale.body))
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
                                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                            }
                        }
                    }
                }.padding(Theme.Space.page)
            }
            .background(Theme.background)
            .navigationTitle("Hand \(session.handNumber) actions")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showActionLog = false } }
            }
        }
        .foregroundStyle(Theme.text).tint(Theme.primary).preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.background)
    }

    @ViewBuilder private var coachSheet: some View {
        if session.coachLevel == .afterHand || session.coachLevel == .off && session.isComplete {
            CoachView(
                reviews: session.handReview, handResult: session.handResultSentence,
                // On request the result is already on the table behind the sheet.
                continueTitle: session.coachLevel == .off ? "Back to the table" : "See the result",
                continuePlaying: { Task { await session.continueAfterReview() } },
                turnOff: session.coachLevel == .off
                    ? nil
                    : {
                        session.quietCoach()
                        Task { await session.continueAfterReview() }
                    })
        } else if let review = session.review {
            CoachView(
                review: review, continueTitle: session.isComplete ? "See the result" : "Continue the hand",
                continuePlaying: { Task { await session.continueAfterReview() } },
                turnOff: {
                    session.quietCoach()
                    Task { await session.continueAfterReview() }
                })
        }
    }

    @ViewBuilder private var completedHand: some View {
        Text(session.result).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
            .multilineTextAlignment(.center)
        ForEach(session.winningCards.keys.sorted(), id: \.self) { winner in
            VStack(spacing: Theme.Space.small) {
                Text(
                    winner == TableSettings.humanSeat
                        ? "Your best five" : "\(session.seats[winner].name)'s best five"
                ).font(Theme.font(Theme.TypeScale.caption))
                HStack(spacing: Theme.Space.tight) {
                    ForEach(session.winningCards[winner] ?? [], id: \.self) {
                        PlayingCard(card: $0, size: .mini, highlighted: true)
                    }
                }
            }
        }
        if session.coachLevel == .off, !session.handReview.isEmpty {
            // On request: the coach graded this hand quietly; a row, not a button, so it is never mistaken
            // for Next hand.
            Button {
                session.openHandReview()
            } label: {
                HStack(spacing: Theme.Space.small) {
                    Image(systemName: "lightbulb")
                    Text("Coach's review: " + CoachView.summary(session.handReview))
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                }
                .font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.active)
                .padding(Theme.Space.panel).frame(maxWidth: .infinity)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            }.buttonStyle(.plain).accessibilityHint("Opens the coach's grades for this hand")
        }
        if !session.handTactics.isEmpty {
            Button {
                showMoves = true
            } label: {
                HStack(spacing: Theme.Space.small) {
                    Image(systemName: "eye")
                    Text(movesSummary).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                }
                .font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.active)
                .padding(Theme.Space.panel).frame(maxWidth: .infinity)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            }.buttonStyle(.plain).accessibilityHint("Explains each move and how to answer it")
        }
        if let note = session.breakNote {
            Text(note).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Space.panel)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        }
        if let finish = session.tournamentResult {
            tournamentFinish(finish)
        } else if session.needsTopUp {
            ActionButton(title: "Top up to \(session.settings.startingStack)", primary: true) {
                session.topUp()
            }
        } else {
            ActionButton(title: "Next hand", primary: true) { Task { await session.startHand() } }
        }
    }

    /// Shown in place of Next hand when the tournament is over for you.
    @ViewBuilder private func tournamentFinish(_ finish: TournamentResult) -> some View {
        VStack(spacing: Theme.Space.small) {
            Text(finish.headline).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
            Text(finish.detail).font(Theme.font(Theme.TypeScale.small))
                .foregroundStyle(finish.isPaid ? Theme.active : Theme.secondaryText)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            .accessibilityElement(children: .combine)
        HStack(spacing: Theme.Space.ten) {
            ActionButton(title: "Back to Setup") {
                session.stop()
                leave()
            }
            if let newTournament {
                ActionButton(title: "New tournament", primary: true) {
                    session.stop()
                    newTournament()
                }
            }
        }
    }

    /// "Moves used on you: The overbet, The check-raise", newest last.
    private var movesSummary: String {
        let titles = session.handTactics.map(\.tactic.title)
        var unique: [String] = []
        for title in titles where !unique.contains(title) { unique.append(title) }
        return "Moves used on you: " + unique.joined(separator: ", ")
    }

    @ViewBuilder private func humanControls(_ legal: LegalActions) -> some View {
        let notes = session.coachNotes
        // The odds box shows only when a bet is faced. Otherwise the what-if panel shows how the coach
        // would grade the play you are about to make, once the coach can judge it. Notes ride inside
        // whichever panel shows, so the buttons stay on screen.
        if legal.callAmount != nil, session.coachVisible, let advice = session.advice {
            // The readout already states the pot and price, so the pot note is left out to keep one line.
            CallAdviceView(
                advice: advice, why: session.callDetail.map { detail in { openWhatIf(detail) } },
                notes: notes.filter { !$0.hasPrefix(CoachNotes.bigPotPrefix) })
        } else if let preview = session.preview(wager: selectedAmount) {
            WhatIfPanel(preview: preview, notes: notes, outs: session.heroOuts) { openWhatIf(preview.detail) }
        } else if !notes.isEmpty {
            CoachNotesView(notes: notes)
        }
        TurnTimer(
            remaining: session.timeRemaining, total: session.settings.timer.rawValue,
            fraction: session.timeRemainingFraction)
        if let callAmount = legal.callAmount {
            let heroStack = session.seats[TableSettings.humanSeat].stack
            let callIsAllIn = callAmount >= heroStack
            if let raiseRange = legal.raiseRange {
                HStack(spacing: Theme.Space.medium) {
                    ForEach(Array(session.betChoices.prefix(3))) { choice in
                        sizeChoice(choice)
                    }
                    Button {
                        showSizing = true
                    } label: {
                        choiceLabel("Other", "…", selected: false)
                    }.buttonStyle(.plain)
                }
                let chosenRaise =
                    selectedAmount ?? session.betChoices.dropFirst().first?.amount ?? session.betChoices.first?.amount
                    ?? raiseRange.lowerBound
                let raiseIsAllIn = chosenRaise >= raiseRange.upperBound
                HStack(spacing: Theme.Space.ten) {
                    ActionButton(title: "Fold") { play(.fold) }
                    ActionButton(
                        title: callIsAllIn ? "Call all-in" : "Call \(session.formatChips(callAmount))", primary: true
                    ) { play(.call) }
                    ActionButton(
                        title: raiseIsAllIn
                            ? "All-in" : "Raise \(session.formatChips(chosenRaise))"
                    ) {
                        if let action = session.wagerAction(amount: chosenRaise) { play(action) }
                    }
                }
            } else {
                HStack(spacing: Theme.Space.ten) {
                    ActionButton(title: "Fold") { play(.fold) }
                    ActionButton(
                        title: callIsAllIn ? "Call all-in" : "Call \(session.formatChips(callAmount))", primary: true
                    ) { play(.call) }
                }
            }
        } else {
            if let betRange = legal.betRange {
                HStack(spacing: Theme.Space.medium) {
                    ForEach(session.betChoices) { choice in
                        sizeChoice(choice)
                    }
                    Button {
                        showSizing = true
                    } label: {
                        choiceLabel("Other", "…", selected: false)
                    }.buttonStyle(.plain)
                }
                HStack(spacing: Theme.Space.ten) {
                    if legal.canCheck { ActionButton(title: "Check") { play(.check) } }
                    if let amount = selectedAmount ?? session.betChoices.dropFirst().first?.amount
                        ?? session.betChoices.first?.amount
                    {
                        let betIsAllIn = amount >= betRange.upperBound
                        ActionButton(
                            title: betIsAllIn
                                ? "All-in (\(session.formatChips(amount)))" : "Bet \(session.formatChips(amount))",
                            primary: true
                        ) {
                            if let action = session.wagerAction(amount: amount) { play(action) }
                        }
                    }
                }
            } else {
                HStack(spacing: Theme.Space.ten) {
                    if legal.canCheck { ActionButton(title: "Check") { play(.check) } }
                    if legal.raiseRange != nil {
                        ActionButton(title: "Raise", primary: true) { showSizing = true }
                    }
                }
            }
        }
    }

}
