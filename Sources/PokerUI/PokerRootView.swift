import PokerCore
import SwiftUI

/// App entry view: Play, Learn, and History tabs, replaced by the active full-screen table.
public struct PokerRootView: View {
    @State private var store = SettingsStore()
    @State private var historyStore = HistoryStore()
    @State private var session: GameSession?
    @State private var lastHand: [PokerCore.Card] = []
    @State private var tab: RootTab = .play
    @State private var requestedDrill: DrillKind?
    @State private var error: String?
    @State private var sharedSoundPlayer: SoundPlayer?
    private let endgame: (any EndgameEngine)?
    public init(endgame: (any EndgameEngine)? = nil) { self.endgame = endgame }
    public var body: some View {
        Group {
            if let session {
                TableView(
                    session: session,
                    leave: {
                        lastHand = session.mostRecentStartingHand
                        self.session = nil
                        shuffleProsForNextGame()
                    },
                    newTournament: {
                        lastHand = session.mostRecentStartingHand
                        shuffleProsForNextGame()
                        deal()
                    }
                )
                // Keyed by the session, so a new tournament resets all @State (including CoachChat) and deals hand 1.
                .id(ObjectIdentifier(session))
                .task(id: ObjectIdentifier(session)) { if session.handNumber == 0 { await session.startHand() } }
                .onDisappear { session.stop() }
            } else {
                VStack(spacing: 0) {
                    if tab == .play {
                        SetupView(
                            store: store, bankroll: Bankroll(lifetimeNetChips: historyStore.lifetimeNetChips),
                            deal: deal)
                    } else if tab == .learn {
                        LearnView(
                            lastHand: lastHand, historyStore: historyStore, endgame: endgame,
                            requestedDrill: $requestedDrill)
                    } else {
                        HistoryView(store: historyStore) { drill in
                            requestedDrill = drill
                            tab = .learn
                        }
                    }
                    HStack(spacing: Theme.Space.medium) {
                        tabButton(.play, symbol: "rectangle.on.rectangle")
                        tabButton(.learn, symbol: "book")
                        tabButton(.history, symbol: "clock")
                    }.padding(.horizontal, Theme.Space.page).frame(height: Theme.Size.tab)
                        .overlay(alignment: .top) {
                            Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
                        }
                }
                // Scrolled content must not show through the clock and battery: a zero-height bar at the
                // top of the safe area paints the background up to the screen edge, above the scroll views.
                .safeAreaInset(edge: .top, spacing: Theme.Space.none) {
                    Color.clear.frame(height: Theme.Space.none).background(Theme.background, ignoresSafeAreaEdges: .top)
                }
            }
        }.background(Theme.background.ignoresSafeArea()).foregroundStyle(Theme.text).tint(Theme.primary)
            .preferredColorScheme(.dark)
            .alert("Could not open table", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } }))
        {
            Button("OK", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }
    /// The next game at the Pros table seats them differently (a setting on Setup).
    private func shuffleProsForNextGame() {
        if store.settings.tableKind == .pros, store.settings.shufflePros {
            var random = SystemRandomNumberGenerator()
            store.settings.shufflePros(using: &random)
        }
    }
    private func deal() {
        // A new table starts with the dealer button at a random seat, so the first hand is not always
        // the same position.
        do {
            let player: any SoundPlaying
            if store.settings.sounds {
                let sound = sharedSoundPlayer ?? SoundPlayer()
                sharedSoundPlayer = sound
                sound.resumeForSession()
                player = sound
            } else {
                player = SilentSoundPlayer()
            }
            session = try GameSession(
                settings: store.settings, initialButton: Int.random(in: 0..<TableRules.trainerSeats),
                historyStore: historyStore,
                soundPlayer: player, endgame: endgame)
        } catch { self.error = String(describing: error) }
    }
    private func tabButton(_ value: RootTab, symbol: String) -> some View {
        Button {
            tab = value
        } label: {
            VStack(spacing: Theme.Space.tight) {
                Image(systemName: symbol).font(Theme.font(Theme.Size.icon))
                Text(value.rawValue).font(Theme.font(Theme.TypeScale.tiny, weight: .medium))
            }.frame(maxWidth: .infinity).frame(minHeight: Theme.Size.touch)
                .foregroundStyle(tab == value ? Theme.primary : Theme.secondaryText)
        }.buttonStyle(.plain).accessibilityAddTraits(tab == value ? .isSelected : [])
    }
    private enum RootTab: String {
        case play = "Play"
        case learn = "Learn"
        case history = "History"
    }
}

#Preview("Play and Learn") { PokerRootView().frame(width: Theme.Size.sheetWidth) }
