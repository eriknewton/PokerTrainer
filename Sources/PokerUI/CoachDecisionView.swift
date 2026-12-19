import PokerCore
import SwiftUI

struct CoachDecisionView: View {
    let review: StoredDecision
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.page) {
            holding
            headline
            if let why = review.why {
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Text("Why").font(Theme.font(Theme.TypeScale.row, weight: .semibold)).fixedSize(
                        horizontal: false, vertical: true)
                    ForEach(why, id: \.self) { sentence in
                        Text(sentence).font(Theme.font()).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let change = review.whatWouldChangeIt {
                Text("What would change it: " + change).font(Theme.font(Theme.TypeScale.small))
                    .foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if let rule = review.rule {
                panel(
                    "RULE OF THUMB", recommendation: .init(title: rule.title, reason: rule.detail),
                    color: Theme.secondaryText, rule: true)
            }
            if let solver = review.solverAdvice {
                solverPanel(solver)
            }
            panel(
                "THE BASELINE",
                recommendation: .init(title: review.baseline.title, reason: review.chanceSafe(review.baseline.reason)),
                color: Theme.secondaryText)
            if review.repeatsBaseline == true {
                Text("Against \(review.opponentName) the same play is best.")
                    .font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
            } else {
                panel(
                    "AGAINST \(review.opponentName.uppercased())",
                    recommendation: .init(
                        title: review.adjustment.title, reason: review.chanceSafe(review.adjustment.reason)),
                    color: Theme.active)
            }
            options
            if review.rule == nil { Text(review.lesson).font(Theme.font()).foregroundStyle(Theme.secondaryText) }
        }
    }
    private func verdictTag(_ verdict: StoredVerdict) -> some View { VerdictTag(verdict: verdict) }
    private func cards(_ cards: [Card]) -> some View {
        HStack(spacing: Theme.Space.tight) { ForEach(cards, id: \.self) { PlayingCard(card: $0, size: .mini) } }
    }
    private func solverPanel(_ solver: SolverSpotAdvice) -> some View {
        let loss = solver.evLossBB
        let lossText =
            loss < 0.05
            ? "Optimal (0.0 BB lost)"
            : String(format: "%.1f BB EV lost", loss)
        let bestPct = Int((solver.bestFrequency * 100).rounded())
        let playedPct = Int((solver.playedFrequency * 100).rounded())
        let detail =
            "Best solver line: \(solver.bestActionLabel) (\(bestPct)% frequency). Your line frequency: \(playedPct)%."
        return panel(
            "SOLVER CHECK",
            recommendation: .init(title: lossText, reason: detail),
            color: loss < 0.05 ? Theme.azure : Theme.primary)
    }

    private func panel(_ label: String, recommendation: StoredDecision.Recommendation, color: Color, rule: Bool = false)
        -> some View
    {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            Text(label).font(Theme.font(Theme.TypeScale.tiny, weight: .semibold)).tracking(Theme.Space.coachTracking)
                .foregroundStyle(color)
            Text(recommendation.title).font(
                Theme.font(rule ? Theme.TypeScale.row : Theme.TypeScale.subtitle, weight: .semibold))
            Text(recommendation.reason).font(Theme.font()).foregroundStyle(Theme.secondaryText).lineSpacing(
                Theme.Space.tight)
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Theme.Space.panel).padding(.horizontal, Theme.Space.page)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
    private var holding: some View {
        HStack(spacing: Theme.Space.regular) {
            cards(review.cards)
            if !review.board.isEmpty {
                Text("on").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                cards(review.board)
            }
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            Text(review.context).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.regular) {
                    Text(review.headline).font(Theme.number(Theme.TypeScale.hero)).fixedSize()
                    verdictTag(review.verdict)
                }
                VStack(alignment: .leading, spacing: Theme.Space.small) {
                    Text(review.headline).font(Theme.number(Theme.TypeScale.hero)).fixedSize(
                        horizontal: false, vertical: true)
                    verdictTag(review.verdict)
                }
            }
            if review.why == nil {
                Text(review.chanceSafe(review.strength)).font(Theme.font(Theme.TypeScale.row)).lineSpacing(
                    Theme.Space.tight)
            }
        }
    }

    private var options: some View {
        VStack(spacing: Theme.Space.none) {
            ForEach(Array(review.options.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: Theme.Space.regular) {
                    Text(row.label).font(
                        Theme.font(Theme.TypeScale.body, weight: row.isPlayedAction ? .semibold : .regular)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: Theme.Space.tight) {
                        ForEach(row.tags, id: \.self) { tag in
                            Text(tag).foregroundStyle(
                                tag.hasPrefix("Best against") ? Theme.active : Theme.secondaryText
                            )
                            .multilineTextAlignment(.trailing)
                        }
                    }.font(Theme.font()).frame(maxWidth: .infinity, alignment: .trailing)
                }.fixedSize(horizontal: false, vertical: true).padding(.vertical, Theme.Space.optionRow)
                Rectangle().fill(Theme.divider).frame(height: Theme.Space.hairline)
            }
        }
    }

}
