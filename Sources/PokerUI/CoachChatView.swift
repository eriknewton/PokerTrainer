import SwiftUI

/// "Ask the coach": structured offline Q&A plus optional Claude chat about the hand in front of you.
struct CoachChatView: View {
    let chat: CoachChat
    /// A fresh picture of the table, taken when each question is sent.
    let table: () -> String
    var depth: CoachDepth = .plainEnglish
    var model: String = CoachChat.defaultModel
    var onDepthChange: ((CoachDepth) -> Void)? = nil
    var onModelChange: ((String) -> Void)? = nil
    var offlineAnswer: ((CoachChat.OfflineTopic) -> String)? = nil
    var done: () -> Void
    @State private var draft = ""
    /// Every question sent, so a copy the keyboard puts back into the box can be recognized and cleared.
    @State private var sent: Set<String> = []
    /// Bumped on every send so the text box is rebuilt empty: the keyboard cannot write a pending word
    /// suggestion back into a box that no longer exists.
    @State private var fieldGeneration = 0
    @FocusState private var fieldFocused: Bool
    @State private var keyDraft = ""
    @State private var showKeySetup = false
    @State private var selectedDepth: CoachDepth = .plainEnglish
    @State private var selectedModel: String = CoachChat.defaultModel

    static let starters = [
        "What is the coach's best play here, and why?",
        "What should I be noticing right now?",
        "How do I work out my chance to win here?",
        "Why was my last move graded that way?",
    ]
    private enum Metrics {
        static let bubbleRadius: CGFloat = 14
        static let fieldRadius: CGFloat = 18
        static let sendIcon: CGFloat = 30
        static let youInset: CGFloat = 40
        static let coachInset: CGFloat = 24
        static let maximumDraftLines = 4
    }

    var body: some View {
        NavigationStack {
            Group {
                if showKeySetup {
                    keySetup
                } else if chat.hasKey {
                    conversation
                } else {
                    offlineConversation
                }
            }
            .navigationTitle("Ask the coach")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) }
                ToolbarItem(placement: .cancellationAction) {
                    Menu {
                        Menu("Depth: \(selectedDepth.rawValue)") {
                            ForEach(CoachDepth.allCases, id: \.self) { option in
                                Button {
                                    selectedDepth = option
                                    onDepthChange?(option)
                                } label: {
                                    if option == selectedDepth {
                                        Label(option.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(option.rawValue)
                                    }
                                }
                            }
                        }
                        if chat.hasKey {
                            Menu("Model") {
                                ForEach(CoachChat.availableModels, id: \.id) { item in
                                    Button {
                                        selectedModel = item.id
                                        onModelChange?(item.id)
                                    } label: {
                                        if item.id == selectedModel {
                                            Label(item.label, systemImage: "checkmark")
                                        } else {
                                            Text(item.label)
                                        }
                                    }
                                }
                            }
                        }
                        if !chat.lines.isEmpty { Button("Start over") { chat.reset() } }
                        if chat.hasKey {
                            Button("Remove my key", role: .destructive) { chat.removeKey() }
                        } else {
                            Button(showKeySetup ? "Back to offline coach" : "Connect Claude API key") {
                                showKeySetup.toggle()
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }.accessibilityLabel("Chat options")
                }
            }
            .background(Theme.background)
            .onAppear {
                selectedDepth = depth
                selectedModel = model
            }
        }
        .foregroundStyle(Theme.text).tint(Theme.primary)
        .presentationDetents([.large])
        .presentationBackground(Theme.background)
        .preferredColorScheme(.dark)
    }

    private var offlineConversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.ten) {
                    Text(
                        "Quick offline coach answers from the game's own calculations. Tap a question below, or connect your own Claude key for open-ended chat."
                    ).font(Theme.font(Theme.TypeScale.body)).foregroundStyle(Theme.secondaryText)
                    if let offlineAnswer {
                        ForEach(CoachChat.OfflineTopic.allCases) { topic in
                            Button {
                                chat.askOffline(topic, answer: offlineAnswer(topic))
                            } label: {
                                Text(topic.rawValue).font(Theme.font(Theme.TypeScale.body, weight: .medium))
                                    .foregroundStyle(Theme.azure).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.ten)
                                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Space.ten))
                            }.buttonStyle(.plain)
                        }
                    }
                    ForEach(chat.lines) { line in bubble(line).id(line.id) }
                    Button {
                        showKeySetup = true
                    } label: {
                        Label("Connect Claude API key for open chat", systemImage: "key")
                            .font(Theme.font(Theme.TypeScale.small, weight: .semibold))
                            .foregroundStyle(Theme.primary).frame(maxWidth: .infinity, minHeight: Theme.Size.touch)
                    }.buttonStyle(.plain)
                }.padding(Theme.Space.page)
            }
            .onChange(of: chat.lines.count) { _, _ in
                if let last = chat.lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .top) } }
            }
        }
    }

    private var conversation: some View {
        VStack(spacing: Theme.Space.none) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.ten) {
                        if chat.lines.isEmpty {
                            Text(
                                "Ask anything about this hand, however basic. The coach sees what you can see: your cards, the board, every bet, and the coach's own numbers."
                            ).font(Theme.font(Theme.TypeScale.body)).foregroundStyle(Theme.secondaryText)
                            ForEach(Self.starters, id: \.self) { question in
                                Button {
                                    send(question)
                                } label: {
                                    Text(question).font(Theme.font(Theme.TypeScale.body, weight: .medium))
                                        .foregroundStyle(Theme.azure).multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.ten)
                                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Space.ten))
                                }.buttonStyle(.plain)
                            }
                        }
                        ForEach(chat.lines) { line in bubble(line).id(line.id) }
                        if chat.waiting {
                            HStack(spacing: Theme.Space.medium) {
                                ProgressView().tint(Theme.azure)
                                Text("The coach is thinking…").font(Theme.font(Theme.TypeScale.small))
                                    .foregroundStyle(Theme.dim)
                            }.id("waiting")
                        }
                    }.padding(Theme.Space.page)
                }
                .onChange(of: chat.lines.count) { _, _ in
                    if let last = chat.lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .top) } }
                }
                .onChange(of: chat.waiting) { _, waiting in
                    if waiting { withAnimation { proxy.scrollTo("waiting") } }
                }
            }
            inputBar
        }
    }

    private func bubble(_ line: CoachChat.Line) -> some View {
        let you = line.role == .you
        return HStack {
            if you { Spacer(minLength: Metrics.youInset) }
            Text(line.text).font(Theme.font(Theme.TypeScale.row))
                .foregroundStyle(line.role == .problem ? Theme.azure : Theme.text).textSelection(.enabled)
                .padding(.horizontal, Theme.Space.regular).padding(.vertical, Theme.Space.ten)
                .background(
                    you ? Theme.secondaryButton : Theme.surface,
                    in: RoundedRectangle(cornerRadius: Metrics.bubbleRadius))
            if !you { Spacer(minLength: Metrics.coachInset) }
        }
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespaces).isEmpty && !chat.waiting }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: Theme.Space.medium) {
            TextField("Ask a question…", text: $draft, axis: .vertical).lineLimit(1...Metrics.maximumDraftLines)
                .id(fieldGeneration).focused($fieldFocused)
                .font(Theme.font(Theme.TypeScale.row)).padding(.horizontal, Theme.Space.regular)
                .padding(.vertical, Theme.Space.ten)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Metrics.fieldRadius))
                .submitLabel(.send).onSubmit { send(draft) }
                // When the coach answers, a box still holding the question just sent is cleared.
                .onChange(of: chat.lines.count) { clearSentCopy() }
            Button {
                send(draft)
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: Metrics.sendIcon))
                    .foregroundStyle(canSend ? Theme.primary : Theme.dim)
            }.disabled(!canSend).accessibilityLabel("Send")
        }.padding(.horizontal, Theme.Space.regular).padding(.vertical, Theme.Space.medium).background(Theme.background)
    }

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let refocus = fieldFocused
        sent.insert(Self.normalized(question))
        draft = ""
        fieldGeneration += 1
        if refocus { DispatchQueue.main.async { fieldFocused = true } }
        let snapshot = table()
        let chosenDepth = selectedDepth
        let chosenModel = selectedModel
        Task { await chat.ask(question, table: snapshot, depth: chosenDepth, model: chosenModel) }
        // The keyboard can commit a pending word suggestion just after the box is emptied, which puts the
        // whole question back; clear it again once that commit has landed.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.recommitDelay) { clearSentCopy() }
    }

    /// Long enough for the keyboard's late commit of a suggestion (one or two screen frames) to land.
    private static let recommitDelay: TimeInterval = 0.15

    /// Empties the box only when it holds a question already sent, never something new being typed.
    private func clearSentCopy() {
        guard !draft.isEmpty, sent.contains(Self.normalized(draft)) else { return }
        let refocus = fieldFocused
        draft = ""
        fieldGeneration += 1
        if refocus { DispatchQueue.main.async { fieldFocused = true } }
    }

    /// Case, spacing and a trailing return ignored, so a re-committed copy still matches what was sent.
    static func normalized(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private var keySetup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.panel) {
                if let last = chat.lines.last, last.role == .problem {
                    Text(last.text).font(Theme.font(Theme.TypeScale.body, weight: .medium)).foregroundStyle(Theme.azure)
                }
                Text("The chat coach runs on Claude and needs your own API key. Questions cost about 2 cents each.")
                    .font(Theme.font(Theme.TypeScale.row))
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    step("1", "On a computer, go to console.anthropic.com and sign in.")
                    step("2", "Under Billing, add a little credit and set a monthly limit (for example $10).")
                    step("3", "Under API keys, create a key and copy it.")
                    step("4", "Paste it below. It is kept in this iPhone's Keychain, on this phone only.")
                }
                SecureField("Paste your API key", text: $keyDraft)
                    .font(.system(size: Theme.TypeScale.row, design: .monospaced)).padding(Theme.Space.regular)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Space.ten))
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                ActionButton(title: "Save key", primary: true) {
                    chat.saveKey(keyDraft)
                    keyDraft = ""
                    if chat.hasKey { showKeySetup = false }
                }.disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text("Everything else in the app works without a key, and offline.")
                    .font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.dim)
            }.padding(Theme.Space.page + Theme.Space.tight)
        }
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.medium) {
            Text(number).font(Theme.font(Theme.TypeScale.small, weight: .bold)).foregroundStyle(Theme.azure)
                .frame(width: Theme.Space.page)
            Text(text).font(Theme.font(Theme.TypeScale.body)).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
