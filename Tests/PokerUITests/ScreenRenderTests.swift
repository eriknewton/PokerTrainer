#if canImport(AppKit)
    import AppKit
    import Foundation
    import SwiftUI
    import Testing
    import PokerCore
    @testable import PokerUI

    /// Reviewer tool, not a correctness test: draws the real screens on the Mac at iPhone size so the
    /// layout can be compared with `design/` without an iPhone simulator. Off unless
    /// `POKERUI_RENDER_DIR` names a folder for the PNG files. Mac rendering is close to, but not the
    /// same as, an iPhone (fonts and native controls differ slightly).
    private enum RenderConfig {
        static let directory = ProcessInfo.processInfo.environment["POKERUI_RENDER_DIR"]
        /// The 390 by 844 design artboard less a notched iPhone's top (47) and bottom (34) safe areas:
        /// the height the app really gets on a 6.1 inch phone.
        static let screen = CGSize(width: 390, height: 844 - 47 - 34)
        /// Time for SwiftUI layout and the off-actor equity estimate to settle before drawing.
        static let settle: Duration = .milliseconds(500)
        static let seedsToTry: ClosedRange<UInt64> = 1...300
        static let decisionLimit = 200
    }

    @MainActor private func render<V: View>(
        _ view: V, name: String, scrollToBottom: Bool = false, size: CGSize = RenderConfig.screen
    ) async throws {
        let directory = URL(fileURLWithPath: try #require(RenderConfig.directory))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = view.frame(width: size.width, height: size.height).background(Theme.background)
            .foregroundStyle(Theme.text).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: RenderConfig.settle)
        host.layoutSubtreeIfNeeded()
        if scrollToBottom {
            func scrollView(in view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView { return scroll }
                return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
            }
            let scroll = try #require(scrollView(in: host))
            let document = try #require(scroll.documentView)
            // SwiftUI's pinned footer is represented as a native bottom content inset.
            let bottom = max(0, document.bounds.height - scroll.contentView.bounds.height + scroll.contentInsets.bottom)
            try #require(bottom > 0, "The screen must have scrolling content")
            scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? bottom : 0))
            scroll.reflectScrolledClipView(scroll.contentView)
            host.layoutSubtreeIfNeeded()
        }
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: directory.appendingPathComponent(name + ".png"))
    }

    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderStaticScreens() async throws {
        let defaults = try #require(UserDefaults(suiteName: "PokerTrainer.render.\(UUID().uuidString)"))
        try await render(SetupView(store: SettingsStore(defaults: defaults), deal: {}), name: "setup")
        try await render(StartingHandsView(lastHand: PreviewData.cards("Ks Js")), name: "learn")
        try await render(
            CoachView(review: PreviewData.review, continuePlaying: {}, turnOff: {}), name: "coach-well-played")
        try await render(
            CoachView(review: PreviewData.costlyReview, continuePlaying: {}, turnOff: {}), name: "coach-costly")
        try await render(
            CoachView(
                reviews: PreviewData.handReviews, handResult: "You won 14 chips this hand.", openFirstCostly: false,
                continuePlaying: {}, turnOff: {}), name: "coach-hand-list")
        try await render(
            CoachView(
                reviews: PreviewData.handReviews, handResult: "You won 14 chips this hand.", continuePlaying: {},
                turnOff: {}), name: "coach-hand-detail")
        try await render(PokerRootView(), name: "root")
    }

    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderDrillScreens() async throws {
        let suite = "PokerTrainer.drill-render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let progress = DrillProgress(defaults: defaults)
        let priceSeed: UInt64 = 7
        let chanceSeed: UInt64 = 17
        let callSeed: UInt64 = 27
        let price = DrillVisit(kind: .price, progress: progress, seed: priceSeed)
        await price.load()
        try await render(DrillView(visit: price, back: {}), name: "drill-price-question")
        let priceQuestion = try #require(price.question)
        let priceAnswer = try #require((0..<DrillRules.answerCount).first { priceQuestion.accepts($0) })
        price.choose(priceAnswer)
        try await render(DrillView(visit: price, back: {}), name: "drill-price-answer")
        let chance = DrillVisit(kind: .chance, progress: progress, seed: chanceSeed)
        await chance.load()
        let chanceQuestion = try #require(chance.question)
        let chanceAnswer = try #require(ChanceBand.allCases.first { chanceQuestion.accepts($0.rawValue) })
        chance.choose(chanceAnswer.rawValue)
        try await render(DrillView(visit: chance, back: {}), name: "drill-chance-answer")
        let call = DrillVisit(kind: .call, progress: progress, seed: callSeed)
        await call.load()
        try await render(DrillView(visit: call, back: {}), name: "drill-call-question")
        call.choose(DrillDecision.call.rawValue)
        try await render(DrillView(visit: call, back: {}), name: "drill-call-answer")
        try await render(LearnView(progress: progress), name: "learn-menu")
    }

    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderHistoryScreens() async throws {
        let directory = HistoryFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(directory: directory)
        try await render(HistoryView(store: store), name: "history-empty")
        HistoryFixtures.records.forEach(store.append)
        try await render(
            HistoryView(store: store, calendar: HistoryFixtures.calendar, now: HistoryFixtures.referenceDate),
            name: "history-list")
        try await render(
            HistoryView(
                store: store, calendar: HistoryFixtures.calendar, now: HistoryFixtures.referenceDate, page: .patterns),
            name: "patterns")
        var solverDecision = StoredDecision(PreviewData.costlyReview)
        solverDecision.solverAdvice = SolverSpotAdvice(
            bestActionLabel: "Fold", bestFrequency: 0.92, playedFrequency: 0.08,
            evLossBB: 3.4, bestEVBB: 0.0, playedEVBB: -3.4, reusedCache: false)
        try await render(
            ScrollView {
                CoachDecisionView(review: solverDecision).padding(Theme.Space.page)
            }, name: "coach-ev-loss")
        let replayHand = HistoryFixtures.record()
        let replayLedger = LedgerHand(
            id: replayHand.id, date: replayHand.date, table: TableKind.pros.rawValue, startingStack: 200,
            position: replayHand.position, cards: replayHand.cards, board: replayHand.board,
            netChips: replayHand.netChips, pot: 28, showdown: true, winners: [0],
            opponents: TableSettings().opponents.map { .init(seat: $0.id, name: $0.name, style: $0.styleLabel) },
            actions: [
                .init(seat: 0, street: .preflop, kind: .raise, paid: 6),
                .init(seat: 2, street: .preflop, kind: .call, paid: 4),
                .init(seat: 2, street: .flop, kind: .check, paid: 0),
                .init(seat: 0, street: .flop, kind: .bet, paid: 8),
                .init(seat: 2, street: .flop, kind: .call, paid: 8),
            ],
            grades: [], bigBlind: 2)
        try await render(HandReplayView(hand: replayHand, ledger: replayLedger, close: {}), name: "hand-replay")
        try await render(CoachView(hand: replayHand, ledger: replayLedger, close: {}), name: "history-hand")
    }

    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderLiveTableStates() async throws {
        var wanted: Set<String> = ["table-preflop", "table-first-to-act", "table-facing-bet", "table-showdown"]
        for seed in RenderConfig.seedsToTry where !wanted.isEmpty {
            var settings = TableSettings()
            settings.timer = .fifteen
            settings.coach = .afterHand
            let session = try GameSession(settings: settings, seed: seed, actionPause: 0, boardPause: 0)
            await session.startHand()
            var decisions = 0
            while !session.isComplete, decisions < RenderConfig.decisionLimit {
                decisions += 1
                guard let legal = session.humanLegalActions else { break }
                let state: String? =
                    session.board.isEmpty
                    ? "table-preflop"
                    : legal.callAmount != nil ? "table-facing-bet" : legal.betRange != nil ? "table-first-to-act" : nil
                if let state, wanted.contains(state) {
                    // The call readout and the what-if panel appear once the chance estimate is in.
                    await session.adviceTask?.value
                    try await render(TableView(session: session, leave: {}), name: state)
                    wanted.remove(state)
                }
                await session.act(legal.canCheck ? .check : legal.callAmount != nil ? .call : .fold)
                if session.reviewPresented { await session.continueAfterReview() }
            }
            if session.reviewPresented { await session.continueAfterReview() }
            let revealedOpponents = session.seats.dropFirst().filter { !$0.cards.isEmpty }.count
            if session.isComplete, revealedOpponents > 0, wanted.contains("table-showdown") {
                try await render(TableView(session: session, leave: {}), name: "table-showdown")
                wanted.remove("table-showdown")
            }
            session.stop()
        }
        #expect(wanted.isEmpty, "States never reached: \(wanted)")
    }
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderPhoneFeedbackScreens() async throws {
        let suite = "PokerTrainer.feedback-render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.settings.buyIn = .short
        store.settings.sounds = true
        try await render(SetupView(store: store, deal: {}), name: "setup-buyin")
        try await render(SetupView(store: store, deal: {}), name: "setup-buyin-bottom", scrollToBottom: true)
        store.settings.setTable(.lowStakes)
        try await render(SetupView(store: store, deal: {}), name: "setup-low-stakes")
        try await render(SetupView(store: store, deal: {}), name: "setup-low-stakes-bottom", scrollToBottom: true)
        store.settings.setTable(.mixed)
        var settings = store.settings
        settings.timer = .off
        let session = try GameSession(settings: settings, seed: 7, actionPause: 0, boardPause: 0, initialButton: 3)
        defer { session.stop() }
        await session.startHand()
        try #require(session.isHumanTurn)
        try await render(TableView(session: session, leave: {}), name: "table-chart-button")
        let model = TableChartModel(position: .cutoff, cards: PreviewData.cards("As Ks"))
        try await render(TableChartSheet(model: model, done: {}), name: "table-chart-sheet")
        try await render(
            TableChartSheet(model: model, done: {}), name: "table-chart-sheet-bottom", scrollToBottom: true)
    }
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderFoldWhenBeatenScreens() async throws {
        let session = try await BettingSessionFixture.session()
        defer { session.stop() }
        let advice = try #require(session.advice)
        try #require(advice.assumption == "Against the hands Otis would bet this way.")
        try await render(TableView(session: session, leave: {}), name: "table-facing-cautious-bet")
        await session.act(.call)
        let review = try #require(session.review)
        try #require(review.grade.verdict == .costly)
        try await render(CoachView(review: review, continuePlaying: {}, turnOff: {}), name: "coach-fold-when-beaten")
    }

    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderCoachWhyScreens() async throws {
        let cards = PreviewData.cards("Ks 7d")
        let positions: [Position] = [.underTheGun, .hijack, .cutoff, .button, .smallBlind, .bigBlind]
        let seats = positions.enumerated().map { index, position in
            SeatSnapshot(
                playerID: "\(index)", displayName: index == 0 ? "You" : "Otis", stack: 200,
                position: position, folded: false, isAllIn: false, streetBet: index == 4 ? 1 : index == 5 ? 2 : 0,
                totalContribution: index == 4 ? 1 : index == 5 ? 2 : 0, holeCards: index == 0 ? cards : [])
        }
        let context = try PolicyContext(
            snapshot: .init(state: .preflop, seats: seats, button: 3, board: [], potTotal: 3, actingSeat: 0),
            legalActions: .init(canFold: true, canCheck: false, callAmount: 2, betRange: nil, raiseRange: 4...200),
            bigBlind: 2)
        let spot = CoachSpot(
            context: context, chanceToWin: nil, estimatedOpponentCount: 0, assumption: "",
            opponents: (1..<seats.count).map {
                .init(seat: $0, name: "Otis", personality: .solid, position: positions[$0])
            })
        let review = DecisionReview(
            id: 10, spot: spot, grade: CoachGrader.grade(spot: spot, played: .fold), context: "The pot was 3.")
        try await render(CoachView(review: review, continuePlaying: {}, turnOff: {}), name: "coach-why-fold-preflop")
        try await render(
            CoachView(review: review, continuePlaying: {}, turnOff: {}), name: "coach-why-fold-preflop-bottom",
            scrollToBottom: true)
        try await render(
            CoachView(review: PreviewData.review, continuePlaying: {}, turnOff: {}), name: "coach-why-value-bet")
        let session = try await BettingSessionFixture.session()
        defer { session.stop() }
        await session.act(.call)
        let costly = try #require(session.review)
        try await render(CoachView(review: costly, continuePlaying: {}, turnOff: {}), name: "coach-why-costly-call")
        try await render(
            CoachView(review: costly, continuePlaying: {}, turnOff: {}), name: "coach-why-costly-call-bottom",
            scrollToBottom: true)
        try await render(RulesOfThumbView(back: {}), name: "learn-rules")
        try await render(RulesOfThumbView(back: {}), name: "learn-rules-bottom", scrollToBottom: true)
        let model = TableChartModel(position: .bigBlind, cards: PreviewData.cards("As 8d"), opener: .cutoff)
        try await render(TableChartSheet(model: model, done: {}), name: "table-chart-big-blind")
    }
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderHabitBankrollBreakScreens() async throws {
        let directory = HistoryFixtures.temporaryDirectory()
        let suite = "PokerTrainer.habit-render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        let history = HistoryStore(directory: directory)
        history.append(HistoryFixtures.record(decisions: HistoryFixtures.habitDecisions))
        for index in 1..<HistoryFixtures.recordCount {
            history.append(
                HistoryFixtures.record(
                    number: index + 1,
                    date: HistoryFixtures.referenceDate.addingTimeInterval(-Double(index)), net: 0, decisions: []))
        }
        try await render(
            HistoryView(store: history, calendar: HistoryFixtures.calendar, now: HistoryFixtures.referenceDate),
            name: "history-habits")
        try await render(
            HistoryView(store: history, calendar: HistoryFixtures.calendar, now: HistoryFixtures.referenceDate),
            name: "history-habits-bottom", scrollToBottom: true)
        let settings = SettingsStore(defaults: defaults)
        let thinChips = 1_400
        try await render(
            SetupView(
                store: settings, bankroll: Bankroll(lifetimeNetChips: thinChips - Bankroll.startingChips), deal: {}),
            name: "setup-bankroll-thin", scrollToBottom: true)
        let session = try await BreakNoteFixture.atThree()
        defer { session.stop() }
        try await render(TableView(session: session, leave: {}), name: "table-break-note")
        try await render(RulesOfThumbView(back: {}), name: "rules-away-from-cards", scrollToBottom: true)
    }

    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderWhatIfScreens() async throws {
        var settings = TableSettings()
        settings.timer = .fifteen
        settings.coach = .everyDecision
        // Button on seat 3 puts you under the gun, first to act before the flop.
        let session = try GameSession(settings: settings, seed: 4, actionPause: 0, boardPause: 0, initialButton: 3)
        defer { session.stop() }
        await session.startHand()
        try await render(TableView(session: session, leave: {}), name: "whatif-table")
        let preview = try #require(session.preview(wager: nil))
        try await render(WhatIfSheet(detail: preview.detail, done: {}), name: "whatif-sheet")
        let chat = CoachChat()
        chat.hasKey = false
        try await render(CoachChatView(chat: chat, table: { "" }, done: {}), name: "chat-key-setup")
        let brief = session.tableBrief
        try brief.write(
            to: URL(fileURLWithPath: try #require(RenderConfig.directory)).appendingPathComponent("brief.txt"),
            atomically: true, encoding: .utf8)
    }

    /// Draws the Patterns page from a real saved history file named by `POKERUI_RENDER_HISTORY`, the way
    /// the app first opens it after this update: the ledger is started from the detailed hands.
    @MainActor
    @Test(
        .enabled(
            if: RenderConfig.directory != nil && ProcessInfo.processInfo.environment["POKERUI_RENDER_HISTORY"] != nil))
    func renderPatternsFromSavedHistory() async throws {
        let source = URL(fileURLWithPath: ProcessInfo.processInfo.environment["POKERUI_RENDER_HISTORY"]!)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "PokerRender-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent(HistoryStore.fileName))
        let store = HistoryStore(directory: directory)
        let tallPage = CGSize(width: RenderConfig.screen.width, height: 3_000)
        try await render(
            ScrollView { PatternsView(store: store).padding(Theme.Space.page) }, name: "patterns-full", size: tallPage)
        try await render(HistoryView(store: store, page: .patterns), name: "patterns-screen")
    }

    /// The Pros table: Setup with the Pros strip, a finished hand with the moves link, the moves sheet,
    /// and the Patterns page's read panel after a sitting of hands.
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderProsScreens() async throws {
        let suite = "PokerTrainer.pros-render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.settings.setTable(.pros)
        try await render(SetupView(store: store, deal: {}), name: "setup-pros")
        var shuffleRandom = SeededGenerator(seed: 0x5A1)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PokerPros-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let history = HistoryStore(directory: folder)
        var settings = store.settings
        settings.timer = .off
        settings.coach = .off
        let session = try GameSession(
            settings: settings, seed: 21, actionPause: 0, boardPause: 0, historyStore: history)
        defer { session.stop() }
        var shown = false
        var showedCards = false
        for hand in 0..<120 {
            if session.needsTopUp { session.topUp() }
            await session.startHand()
            var decisions = 0
            while !session.isComplete, decisions < RenderConfig.decisionLimit, let legal = session.humanLegalActions {
                decisions += 1
                // A stand-in that opens a few hands and calls one bet: enough to draw the pros' moves.
                let action: PlayerAction =
                    legal.canCheck
                    ? (hand % 3 == 0 && legal.betRange != nil ? .bet(legal.betRange!.lowerBound) : .check)
                    : (legal.callAmount ?? 0) <= TableSettings.bigBlind * 4 ? .call : .fold
                await session.act(action)
            }
            if !showedCards, session.isComplete, let show = session.shownCards {
                try await render(TableView(session: session, leave: {}), name: "pros-show-\(show.kind.rawValue)")
                try await render(
                    ProMovesView(notes: session.handTactics, read: session.proRead, done: {}), name: "pros-show-moves")
                showedCards = true
            }
            if !shown, session.isComplete, session.handTactics.count >= 2 {
                try await render(TableView(session: session, leave: {}), name: "pros-hand-end")
                try await render(
                    ProMovesView(notes: session.handTactics, read: session.proRead, done: {}), name: "pros-moves")
                shown = true
            }
        }
        #expect(shown, "No hand had two moves used on you")
        #expect(showedCards, "No pro showed cards")
        store.settings.shufflePros(using: &shuffleRandom)
        try await render(SetupView(store: store, deal: {}), name: "setup-pros-shuffled")
        let tallPage = CGSize(width: RenderConfig.screen.width, height: 3_600)
        try await render(
            ScrollView { PatternsView(store: history).padding(Theme.Space.page) }, name: "pros-patterns", size: tallPage
        )
    }

    /// The coach on request: quiet table, the panel after tapping Coach, the review row after the hand,
    /// the coach sheet with its "Only when I ask" switch at the top, and the Setup caption.
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderOnRequestCoach() async throws {
        var settings = TableSettings()
        settings.timer = .off
        settings.coach = .off
        let session = try GameSession(settings: settings, seed: 4, actionPause: 0, boardPause: 0, initialButton: 3)
        defer { session.stop() }
        await session.startHand()
        try await render(TableView(session: session, leave: {}), name: "onrequest-quiet")
        session.revealCoach()
        try await render(TableView(session: session, leave: {}), name: "onrequest-revealed")
        await session.act(.fold)
        try await render(TableView(session: session, leave: {}), name: "onrequest-hand-end")
        try await render(
            CoachView(
                reviews: session.handReview, handResult: session.handResultSentence, continuePlaying: {}, turnOff: {}),
            name: "coach-sheet-quiet-switch")
        let suite = "PokerTrainer.onrequest-render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.settings.coach = .off
        try await render(SetupView(store: store, deal: {}), name: "setup-coach-on-request")
    }

    /// The coach's note at the table naming the habit a pro is pressing, with the readout it rides in.
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderProsHabitNote() async throws {
        var settings = TableSettings()
        settings.setTable(.pros)
        settings.timer = .off
        settings.coach = .everyDecision
        let session = try GameSession(settings: settings, seed: 33, actionPause: 0, boardPause: 0)
        defer { session.stop() }
        var drawn = false
        hands: for _ in 0..<400 {
            if session.needsTopUp { session.topUp() }
            await session.startHand()
            var decisions = 0
            while !session.isComplete, decisions < RenderConfig.decisionLimit, let legal = session.humanLegalActions {
                decisions += 1
                if legal.callAmount != nil, session.coachNotes.first?.hasPrefix("They know") == true {
                    for _ in 0..<200 where session.advice == nil { try await Task.sleep(for: .milliseconds(10)) }
                    try await render(TableView(session: session, leave: {}), name: "pros-habit-note")
                    drawn = true
                    break hands
                }
                // A stand-in that folds most bets after the flop, the habit the pros press.
                let action: PlayerAction =
                    legal.canCheck ? .check : (legal.callAmount ?? 0) <= TableSettings.bigBlind * 2 ? .call : .fold
                await session.act(action)
                if session.reviewPresented { await session.continueAfterReview() }
            }
            if session.reviewPresented { await session.continueAfterReview() }
        }
        #expect(drawn, "No decision showed the habit note")
    }

    /// Outs at the table: facing a bet with a draw after the flop (outs lead the readout) and choosing
    /// a play with outs and no bet in front of you (the outs line in the what-if panel).
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderOutsScreens() async throws {
        var wanted: Set<String> = ["outs-facing-bet", "outs-turn-facing-bet", "outs-whatif"]
        for seed in RenderConfig.seedsToTry where !wanted.isEmpty {
            var settings = TableSettings()
            settings.timer = .fifteen
            settings.coach = .everyDecision
            let session = try GameSession(settings: settings, seed: seed, actionPause: 0, boardPause: 0)
            await session.startHand()
            var decisions = 0
            while !session.isComplete, decisions < RenderConfig.decisionLimit, let legal = session.humanLegalActions {
                decisions += 1
                if let outs = session.heroOuts, outs.outs > 0 {
                    let name =
                        legal.callAmount == nil
                        ? "outs-whatif" : outs.cardsToCome == 2 ? "outs-facing-bet" : "outs-turn-facing-bet"
                    if wanted.contains(name) {
                        await session.adviceTask?.value
                        for _ in 0..<200 where legal.callAmount != nil && session.advice == nil {
                            try await Task.sleep(for: .milliseconds(10))
                        }
                        try await render(TableView(session: session, leave: {}), name: name)
                        wanted.remove(name)
                    }
                }
                await session.act(legal.canCheck ? .check : legal.callAmount != nil ? .call : .fold)
                if session.reviewPresented { await session.continueAfterReview() }
            }
            if session.reviewPresented { await session.continueAfterReview() }
            session.stop()
        }
        #expect(wanted.isEmpty, "States never reached: \(wanted)")
    }

    /// Tournament screens: Setup with the tournament chosen, the guide, a table with one player out,
    /// heads-up, and the finish panel. Each live table is drawn at a decision where Fold, Call and Raise show.
    @MainActor @Test(.enabled(if: RenderConfig.directory != nil))
    func renderTournamentScreens() async throws {
        let suite = "PokerTrainer.tournament-render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.settings.game = .tournament
        try await render(SetupView(store: store, deal: {}), name: "tournament-setup")
        try await render(TournamentGuideView(back: {}), name: "tournament-guide")
        try await render(TournamentGuideView(back: {}), name: "tournament-guide-bottom", scrollToBottom: true)
        try await render(LearnView(), name: "tournament-learn-menu")
        var settings = store.settings
        settings.timer = .fifteen
        settings.coach = .off
        let chips = TournamentRules.startingChips
        // name, starting stacks, places of the players already out, initial button
        let tables: [(String, [Int], [Int: Int], Int)] = [
            ("tournament-one-out", [chips, 0, chips, chips, chips, chips + chips], [1: 6], 3),
            ("tournament-heads-up", [chips * 2, 0, 0, 0, 0, chips * 4], [1: 6, 2: 5, 3: 4, 4: 3], 5),
        ]
        for (name, stacks, places, button) in tables {
            var drawn = false
            for seed in RenderConfig.seedsToTry where !drawn {
                let session = try GameSession(
                    settings: settings, seed: seed, actionPause: 0, boardPause: 0, initialStacks: stacks,
                    initialButton: button)
                defer { session.stop() }
                session.places = places
                await session.startHand()
                guard let legal = session.humanLegalActions, legal.callAmount != nil, legal.raiseRange != nil else {
                    continue
                }
                try await render(TableView(session: session, leave: {}, newTournament: {}), name: name)
                drawn = true
            }
            #expect(drawn, "No seed reached a decision for \(name)")
        }
        // A short stack with the coach showing every decision: its notes lead with the stack in big blinds.
        var coached = settings
        coached.coach = .everyDecision
        var shortDrawn = false
        for seed in RenderConfig.seedsToTry where !shortDrawn {
            let short = TournamentRules.levels[0].big * 9
            let session = try GameSession(
                settings: coached, seed: seed, actionPause: 0, boardPause: 0,
                initialStacks: [short, chips, chips, chips, chips, chips * 2 - short], initialButton: 0)
            defer { session.stop() }
            await session.startHand()
            guard session.humanLegalActions?.raiseRange != nil, session.coachNotes.first == "You have 9 big blinds"
            else { continue }
            try await render(TableView(session: session, leave: {}, newTournament: {}), name: "tournament-short-stack")
            shortDrawn = true
        }
        #expect(shortDrawn, "No seed reached a short-stack decision")
        // The finish panel: one big blind left heads-up, played until it is lost.
        var finished = false
        for seed in RenderConfig.seedsToTry where !finished {
            let session = try GameSession(
                settings: settings, seed: seed, actionPause: 0, boardPause: 0,
                initialStacks: [TournamentRules.levels[0].big, 0, 0, 0, 0, chips * 5], initialButton: 5)
            defer { session.stop() }
            session.places = [1: 6, 2: 5, 3: 4, 4: 3]
            await session.startHand()
            guard session.tournamentResult != nil else { continue }
            try await render(TableView(session: session, leave: {}, newTournament: {}), name: "tournament-finish")
            finished = true
        }
        #expect(finished, "No seed finished the tournament")
    }
#endif
