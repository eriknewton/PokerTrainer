import PokerCore
import SwiftUI

/// Baseline-first feedback, with an optional current-hand list and in-sheet detail navigation.
public struct CoachView: View {
    let reviews: [StoredDecision]
    let handResult: String?
    let continueTitle: String
    let continuePlaying: () -> Void
    /// Switches the coach to on request; nil hides the switch (it is already on request, or read-only).
    let turnOff: (() -> Void)?
    private var storedHand: HandRecord? = nil
    private var storedLedger: LedgerHand? = nil
    private var isReadOnly: Bool { storedHand != nil }
    @State private var selectedID: Int?
    @State private var showReplay = false

    public init(
        review: DecisionReview, continueTitle: String = "Continue the hand", continuePlaying: @escaping () -> Void,
        turnOff: (() -> Void)?
    ) {
        reviews = [StoredDecision(review)]
        handResult = nil
        self.continueTitle = continueTitle
        self.continuePlaying = continuePlaying
        self.turnOff = turnOff
        _selectedID = State(initialValue: review.id)
    }
    public init(
        reviews: [DecisionReview], handResult: String, openFirstCostly: Bool = true,
        continueTitle: String = "See the result", continuePlaying: @escaping () -> Void, turnOff: (() -> Void)?
    ) {
        self.reviews = reviews.map(StoredDecision.init)
        self.handResult = handResult
        self.continueTitle = continueTitle
        self.continuePlaying = continuePlaying
        self.turnOff = turnOff
        _selectedID = State(initialValue: openFirstCostly ? reviews.first { $0.grade.verdict == .costly }?.id : nil)
    }
    /// Read-only history uses the exact same decision list and detail as the live sheet.
    public init(hand: HandRecord, ledger: LedgerHand? = nil, close: @escaping () -> Void) {
        reviews = hand.decisions
        handResult = hand.result
        continueTitle = ""
        continuePlaying = close
        turnOff = nil
        storedHand = hand
        storedLedger = ledger
        _selectedID = State(initialValue: nil)
    }
    public var body: some View {
        VStack(spacing: Theme.Space.none) {
            header
            reviewContent
            controls
        }.background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary).buttonStyle(.plain)
            .preferredColorScheme(.dark)
            .sheet(isPresented: $showReplay) {
                if let storedHand, let storedLedger {
                    HandReplayView(hand: storedHand, ledger: storedLedger) { showReplay = false }
                }
            }
    }
    private var handList: some View {
        VStack(alignment: .leading, spacing: Theme.Space.page) {
            Text(Self.storedSummary(reviews)).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold))
            if let handResult, !isReadOnly { Text(handResult).font(Theme.font()).foregroundStyle(Theme.secondaryText) }
            ForEach(reviews) { review in
                Button {
                    selectedID = review.id
                } label: {
                    HStack(spacing: Theme.Space.regular) {
                        VStack(alignment: .leading, spacing: Theme.Space.small) {
                            Text(review.street).font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(
                                Theme.secondaryText)
                            Text(review.headline).font(Theme.font(Theme.TypeScale.body, weight: .semibold)).fixedSize(
                                horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        verdictTag(review.verdict)
                        Image(systemName: "chevron.right").foregroundStyle(Theme.secondaryText)
                    }.frame(minHeight: Theme.Size.touch).padding(.vertical, Theme.Space.optionRow)
                }.accessibilityLabel("\(review.street). \(review.headline). \(review.verdict.rawValue). Open decision")
                Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
            }
        }
    }
    private func detail(_ review: StoredDecision) -> some View { CoachDecisionView(review: review) }
    private func verdictTag(_ verdict: StoredVerdict) -> some View { VerdictTag(verdict: verdict) }
    private func cards(_ cards: [Card]) -> some View {
        HStack(spacing: Theme.Space.tight) { ForEach(cards, id: \.self) { PlayingCard(card: $0, size: .mini) } }
    }
    static func summary(_ reviews: [DecisionReview]) -> String { storedSummary(reviews.map(StoredDecision.init)) }
    static func storedSummary(_ reviews: [StoredDecision]) -> String {
        guard !reviews.isEmpty else { return "No decisions this hand." }
        let counts = StoredVerdict.allCases.compactMap { verdict -> String? in
            let count = reviews.filter { $0.verdict == verdict }.count
            return count > 0 ? "\(count) \(verdict.rawValue.lowercased())" : nil
        }
        return "\(reviews.count) \(reviews.count == 1 ? "decision" : "decisions"): " + counts.joined(separator: ", ")
            + "."
    }
    private var header: some View {
        HStack {
            Text(storedHand.map { "Hand \($0.handNumber)" } ?? "Coach").font(
                Theme.font(Theme.TypeScale.body, weight: .semibold)
            ).foregroundStyle(Theme.secondaryText)
            Spacer()
            // At the top, far from the big Continue button, so it is never pressed by mistake.
            if let turnOff, !isReadOnly {
                Button(action: turnOff) {
                    Label("Only when I ask", systemImage: "bell.slash")
                        .font(Theme.font(Theme.TypeScale.caption, weight: .medium)).foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, Theme.Space.ten).padding(.vertical, Theme.Space.small)
                        .overlay(Capsule().stroke(Theme.border, lineWidth: Theme.Space.hairline))
                        .frame(minHeight: Theme.Size.touch)
                }.accessibilityHint("The coach keeps watching, and shows its advice only when you tap Coach")
            }
            Button(action: continuePlaying) {
                Image(systemName: "xmark").frame(width: Theme.Size.touch, height: Theme.Size.touch)
            }.accessibilityLabel(isReadOnly ? "Close hand" : "Close coach")
        }.padding(.leading, Theme.Space.page).padding(.trailing, Theme.Space.medium).frame(
            height: Theme.Size.header)
    }

    private var reviewContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.page) {
                if handResult != nil, selectedID != nil {
                    Button {
                        selectedID = nil
                    } label: {
                        Label("All decisions this hand", systemImage: "chevron.left")
                            .font(Theme.font()).frame(minHeight: Theme.Size.touch)
                    }
                }
                if let storedHand, selectedID == nil {
                    // Show the player's own two cards beside the final board, as the decision detail does.
                    HStack(spacing: Theme.Space.regular) {
                        cards(storedHand.cards)
                        if !storedHand.board.isEmpty {
                            Text("on").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(
                                Theme.secondaryText)
                            cards(storedHand.board)
                        }
                    }
                    Text(storedHand.result).font(Theme.font()).foregroundStyle(Theme.secondaryText)
                    if let storedLedger, storedLedger.actions?.isEmpty == false {
                        Button {
                            showReplay = true
                        } label: {
                            HStack(spacing: Theme.Space.small) {
                                Image(systemName: "play.circle")
                                Text("Replay hand step by step")
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                            }
                            .font(Theme.font(Theme.TypeScale.small, weight: .semibold)).foregroundStyle(Theme.primary)
                            .padding(Theme.Space.panel).frame(maxWidth: .infinity)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                        }.buttonStyle(.plain)
                    }
                }
                if let review = reviews.first(where: { $0.id == selectedID }) {
                    detail(review)
                } else if isReadOnly && reviews.isEmpty {
                    Text("The coach was off for this hand.").font(Theme.font()).foregroundStyle(Theme.secondaryText)
                } else {
                    handList
                }
                if !isReadOnly || !reviews.isEmpty {
                    Text("A guide built from standard starting hands and estimated chances.")
                        .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                }
            }.padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.tight)
                .padding(.bottom, Theme.Space.page)
        }
    }

    @ViewBuilder private var controls: some View {
        if !isReadOnly {
            VStack(spacing: Theme.Space.tight) {
                ActionButton(title: continueTitle, primary: true, action: continuePlaying)
            }.padding(.horizontal, Theme.Space.page).padding(.bottom, Theme.Space.coachBottom)
        }
    }

}

#Preview("Coach • well played") {
    CoachView(review: PreviewData.review, continuePlaying: {}, turnOff: {}).frame(width: Theme.Size.sheetWidth)
}
#Preview("Coach • costly") {
    CoachView(review: PreviewData.costlyReview, continuePlaying: {}, turnOff: {}).frame(width: Theme.Size.sheetWidth)
}
#Preview("Coach • hand") {
    CoachView(
        reviews: PreviewData.handReviews, handResult: "You won 14 chips this hand.", openFirstCostly: false,
        continuePlaying: {}, turnOff: {}
    ).frame(width: Theme.Size.sheetWidth)
}
#Preview("Coach • hand detail") {
    CoachView(
        reviews: PreviewData.handReviews, handResult: "You won 14 chips this hand.", continuePlaying: {}, turnOff: {}
    ).frame(width: Theme.Size.sheetWidth)
}
