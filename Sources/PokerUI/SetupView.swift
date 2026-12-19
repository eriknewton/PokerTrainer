import PokerCore
import SwiftUI

/// The approved setup screen, with editable opponents and persistent table controls.
public struct SetupView: View {
    @Bindable var store: SettingsStore
    let bankroll: Bankroll
    var deal: () -> Void
    @State private var editing: OpponentSettings?
    @State private var showTournamentGuide = false
    public init(store: SettingsStore, bankroll: Bankroll = Bankroll(), deal: @escaping () -> Void) {
        self.store = store
        self.bankroll = bankroll
        self.deal = deal
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.regular) {
                heading
                game
                SectionLabel(text: "Opponents")
                ChoiceStrip(
                    values: TableKind.allCases.map(Optional.some),
                    selected: Binding<TableKind?>(
                        get: { store.settings.tableKind },
                        set: { kind in
                            if let kind { store.settings.setTable(kind) }
                        }), label: { $0?.rawValue ?? "" })
                opponents
                if store.settings.tableKind == .pros { prosShuffle }
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    SectionLabel(text: "Coach")
                    ChoiceStrip(values: CoachLevel.allCases, selected: $store.settings.coach, label: { $0.label })
                    if store.settings.coach == .off {
                        Text("The coach still watches and grades every hand. Tap Coach at the table to see its advice.")
                            .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    SectionLabel(text: "Coaching depth").padding(.top, Theme.Space.tight)
                    ChoiceStrip(
                        values: CoachDepth.allCases, selected: $store.settings.coachDepth, label: { $0.rawValue })
                    Text(store.settings.coachDepth.subtitle)
                        .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    SectionLabel(text: "Timer")
                    ChoiceStrip(values: DecisionTimer.allCases, selected: $store.settings.timer, label: { $0.label })
                }
                if store.settings.game == .cash { buyIn }
                stacksInBigBlindsToggle
                fastPaceToggle
                soundsToggle
                orderToggle
            }.padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.large)
        }.safeAreaInset(edge: .bottom, spacing: Theme.Space.none) {
            ActionButton(title: "Deal", primary: true, action: deal)
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.regular).background(
                    Theme.background)
        }.background(Theme.background).foregroundStyle(Theme.text)
            .sheet(item: $editing) { opponent in
                OpponentEditor(opponent: opponent) { updated in
                    if let index = store.settings.opponents.firstIndex(where: { $0.id == updated.id }) {
                        store.settings.opponents[index] = updated
                    }
                    editing = nil
                }
            }
            .sheet(isPresented: $showTournamentGuide) {
                TournamentGuideView(backLabel: "Setup") { showTournamentGuide = false }.preferredColorScheme(.dark)
            }
    }

    /// Cash game or tournament. The tournament's caption states its rules and links to the guide.
    private var game: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SectionLabel(text: "Game")
            ChoiceStrip(values: GameKind.allCases, selected: $store.settings.game, label: { $0.rawValue })
            if store.settings.game == .tournament {
                Text(Self.tournamentCaption).font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                Button {
                    showTournamentGuide = true
                } label: {
                    Label("What changes in a tournament", systemImage: "book")
                        .font(Theme.font(Theme.TypeScale.caption, weight: .semibold)).foregroundStyle(Theme.active)
                        .frame(minHeight: Theme.Size.touch)
                }.buttonStyle(.plain)
            }
        }
    }

    /// Built from the rules so the caption never disagrees with the table.
    static var tournamentCaption: String {
        "Everyone starts with \(TournamentRules.startingChips.formatted()) chips. Blinds rise every \(TournamentRules.handsPerLevel) hands. Last player standing wins; the top \(TournamentRules.placesPaid) are paid."
    }

    private var buyIn: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            SectionLabel(text: "Buy-in")
            ChoiceStrip(values: BuyIn.allCases, selected: $store.settings.buyIn, label: { $0.label })
            Text(
                "Everyone starts with \(store.settings.startingStack) chips. Blinds are \(TableSettings.smallBlind) and \(TableSettings.bigBlind)."
            )
            .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
            Text(bankroll.setupSentence(at: store.settings.buyIn))
                .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func opponentRow(_ opponent: OpponentSettings) -> some View {
        HStack(spacing: Theme.Space.regular) {
            Text(String(opponent.name.prefix(1))).font(Theme.number(Theme.TypeScale.body))
                .frame(width: Theme.Size.avatar, height: Theme.Size.avatar)
                .foregroundStyle(opponent.personality == .solid ? Theme.ink : Theme.text)
                .background(opponent.personality == .solid ? Theme.felt : Theme.secondaryButton, in: Circle())
            VStack(alignment: .leading, spacing: Theme.Space.micro) {
                HStack(spacing: Theme.Space.small) {
                    Text("\(opponent.name), \(opponent.styleLabel.lowercased())").font(
                        Theme.font(Theme.TypeScale.row, weight: .semibold))
                    Spacer(minLength: Theme.Space.small)
                    Text(opponent.skill.rawValue.capitalized).font(Theme.font(Theme.TypeScale.caption))
                        .foregroundStyle(opponent.skill == .strong ? Theme.active : Theme.secondaryText)
                    Image(systemName: "chevron.right").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(
                        Theme.secondaryText)
                }
                Text(opponent.subtitle).lineLimit(1).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(
                    Theme.secondaryText)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(minHeight: Theme.Size.row).contentShape(Rectangle())
    }
    private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("New table").font(Theme.number(Theme.TypeScale.title))
            Spacer()
            Text("Six seats, play chips").font(Theme.font(Theme.TypeScale.small)).foregroundStyle(
                Theme.secondaryText)
        }
    }

    private var opponents: some View {
        VStack(spacing: 0) {
            ForEach(store.settings.opponents) { opponent in
                Button {
                    editing = opponent
                } label: {
                    opponentRow(opponent)
                }.buttonStyle(.plain)
                if opponent.id != store.settings.opponents.last?.id {
                    Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
                }
            }
        }.padding(.horizontal, Theme.Space.panel).background(
            Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private var prosShuffle: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            Toggle(isOn: $store.settings.shufflePros) {
                VStack(alignment: .leading, spacing: Theme.Space.micro) {
                    Text("Shuffle after each game").font(Theme.font(Theme.TypeScale.row, weight: .semibold))
                    Text("New seats, and sometimes the same pro twice").font(Theme.font(Theme.TypeScale.caption))
                        .foregroundStyle(Theme.secondaryText)
                }
            }.toggleStyle(.switch).tint(Theme.primary)
            Button {
                var random = SystemRandomNumberGenerator()
                store.settings.shufflePros(using: &random)
            } label: {
                Label("Shuffle now", systemImage: "shuffle").font(Theme.font(Theme.TypeScale.small, weight: .semibold))
                    .foregroundStyle(Theme.active).frame(minHeight: Theme.Size.touch)
            }.buttonStyle(.plain)
        }.padding(.horizontal, Theme.Space.panel).padding(.top, Theme.Space.small)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private var orderToggle: some View {
        Toggle(isOn: $store.settings.showOrder) {
            VStack(alignment: .leading, spacing: Theme.Space.micro) {
                Text("Order of play").font(Theme.font(Theme.TypeScale.row, weight: .semibold))
                Text("Colored rings show who bets first").font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText)
            }
        }.toggleStyle(.switch).tint(Theme.primary).frame(maxWidth: .infinity).padding(
            .horizontal, Theme.Space.panel
        )
        .frame(height: Theme.Size.toggle).background(
            Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private var stacksInBigBlindsToggle: some View {
        Toggle(isOn: $store.settings.showStacksInBigBlinds) {
            VStack(alignment: .leading, spacing: Theme.Space.micro) {
                Text("Stacks in big blinds").font(Theme.font(Theme.TypeScale.row, weight: .semibold))
                Text("Show stacks, pot, and bets in BB").font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText)
            }
        }.toggleStyle(.switch).tint(Theme.primary).frame(maxWidth: .infinity).padding(
            .horizontal, Theme.Space.panel
        )
        .frame(height: Theme.Size.toggle).background(
            Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private var fastPaceToggle: some View {
        Toggle(isOn: $store.settings.fastPace) {
            VStack(alignment: .leading, spacing: Theme.Space.micro) {
                Text("Fast table pace").font(Theme.font(Theme.TypeScale.row, weight: .semibold))
                Text("Shorter pauses between turns and cards").font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText)
            }
        }.toggleStyle(.switch).tint(Theme.primary).frame(maxWidth: .infinity).padding(
            .horizontal, Theme.Space.panel
        )
        .frame(height: Theme.Size.toggle).background(
            Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

    private var soundsToggle: some View {
        Toggle(isOn: $store.settings.sounds) {
            VStack(alignment: .leading, spacing: Theme.Space.micro) {
                Text("Sounds").font(Theme.font(Theme.TypeScale.row, weight: .semibold))
                Text("Quiet sounds for cards and chips").font(Theme.font(Theme.TypeScale.caption))
                    .foregroundStyle(Theme.secondaryText)
            }
        }.toggleStyle(.switch).tint(Theme.primary).frame(maxWidth: .infinity).padding(
            .horizontal, Theme.Space.panel
        )
        .frame(height: Theme.Size.toggle).background(
            Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }

}

private struct OpponentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var opponent: OpponentSettings
    let save: (OpponentSettings) -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $opponent.name)
                    Picker("Style", selection: $opponent.personality) {
                        ForEach(PlayerPersonality.allCases, id: \.self) { style in
                            Text(style == .solid ? "Strong" : style.rawValue).tag(style)
                        }
                    }
                    Text(
                        opponent.personality == .solid
                            ? "Chooses starting hands carefully and weighs the call price against the chance to win."
                            : opponent.personality.description
                    ).foregroundStyle(Theme.secondaryText)
                    Picker("Skill", selection: $opponent.skill) {
                        ForEach(PlayerSkill.allCases, id: \.self) { skill in Text(skill.rawValue.capitalized).tag(skill)
                        }
                    }
                }.listRowBackground(Theme.surface)
            }.scrollContentBackground(.hidden).background(Theme.background)
                .navigationTitle("Opponent")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }.frame(minHeight: Theme.Size.touch)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            opponent.name = opponent.name.trimmingCharacters(in: .whitespacesAndNewlines)
                            save(opponent)
                        }.disabled(opponent.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).frame(
                            minHeight: Theme.Size.touch)
                    }
                }
        }.preferredColorScheme(.dark).tint(Theme.primary)
    }
}

#Preview("Setup • approved defaults") {
    SetupView(store: SettingsStore(defaults: UserDefaults(suiteName: "PokerTrainer.preview")!), deal: {})
        .frame(width: Theme.Size.sheetWidth).preferredColorScheme(.dark)
}
