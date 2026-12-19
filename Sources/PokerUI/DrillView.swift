import PokerCore
import SwiftUI

struct LearnBackBar: View {
    var count: DrillCount? = nil
    let back: () -> Void
    var body: some View {
        HStack {
            Button(action: back) {
                Label("Learn", systemImage: "chevron.left").font(Theme.font()).frame(minHeight: Theme.Size.touch)
            }.accessibilityLabel("Back to Learn")
            Spacer()
            if let count {
                Text(count.label).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText)
                    .accessibilityLabel("This visit: \(count.label) correct")
            }
        }.padding(.horizontal, Theme.Space.page).frame(height: Theme.Size.header)
    }
}

/// All question and answer states use the existing cards, panels, buttons, and number layout.
struct DrillView: View {
    @Bindable var visit: DrillVisit
    let back: () -> Void
    var body: some View {
        VStack(spacing: Theme.Space.none) {
            LearnBackBar(count: visit.count, back: back)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.panel) {
                    Text(visit.kind.title).font(Theme.number(Theme.TypeScale.title))
                    if let question = visit.question {
                        content(question)
                    } else if let error = visit.error {
                        quiet(error)
                        ActionButton(title: "Try again", primary: true) { visit.next() }
                    } else {
                        quiet("Working it out")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.small).padding(
                        .bottom, Theme.Space.page)
            }
            // Pinned under the scrolling explanation so the way forward is never hidden behind the tab bar.
            if visit.answer != nil, visit.question != nil {
                ActionButton(title: "Next", primary: true) { visit.next() }
                    .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.regular)
            }
        }.background(Theme.background).foregroundStyle(Theme.text).tint(Theme.primary).buttonStyle(.plain)
            .task(id: visit.questionNumber) { await visit.load() }
    }
    @ViewBuilder private func content(_ question: DrillQuestion) -> some View {
        switch question {
        case .price(let question): price(question)
        case .chance(let question): chance(question)
        case .call(let question): call(question)
        case .preflop(let question): preflop(question)
        case .shortStack(let question): shortStack(question)
        case .postflop(let question): postflop(question)
        case .river(let question): river(question)
        case .mistake(let question): mistake(question)
        }
    }
    private func price(_ question: PriceQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            context(question.context)
            prompt(question.prompt)
            answers(question.answers.indices.map { "\(question.answers[$0])%" })
            if visit.answer != nil {
                explanation(question.explanation)
                // Once per visit, after the first worked example.
                if visit.count.answered == 1 { quiet(DrillRules.priceRule) }
            }
        }
    }
    private func chance(_ question: ChanceQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            cards(question.deal)
            quiet(question.assumption)
            prompt(question.prompt)
            answers(ChanceBand.allCases.map(\.title))
            if visit.answer != nil { explanation(question.explanation) }
        }
    }
    private func preflop(_ question: PreflopQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            context(question.context)
            heroCards(question.hero, board: [])
            prompt(question.prompt)
            answers(question.choices)
            if visit.answer != nil { explanation(question.explanation) }
        }
    }
    private func shortStack(_ question: ShortStackQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            context(question.context)
            heroCards(question.hero, board: [])
            prompt(question.prompt)
            answers(question.choices)
            if visit.answer != nil { explanation(question.explanation) }
        }
    }
    private func postflop(_ question: PostflopQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            context(question.context)
            cards(question.deal)
            prompt(question.prompt)
            answers(question.choices)
            if visit.answer != nil { explanation(question.explanation) }
        }
    }
    private func river(_ question: RiverQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            context(question.context)
            quiet("\(question.opponent.name) · \(question.opponent.styleLabel) · \(question.position.rawValue)")
            cards(question.deal)
            prompt(question.prompt)
            answers(question.choices)
            if visit.answer != nil { explanation(question.explanation) }
        }
    }
    private func mistake(_ question: MistakeQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            context(question.context)
            heroCards(question.cards, board: question.board)
            prompt(question.prompt)
            answers(question.choices)
            if visit.answer != nil { explanation(question.explanation) }
        }
    }
    private func call(_ question: CallQuestion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.panel) {
            context(question.context)
            quiet("\(question.opponent.name) · \(question.opponent.styleLabel) · \(question.position.rawValue)")
            cards(question.deal)
            quiet(question.assumption)
            prompt("Call or fold?")
            HStack(spacing: Theme.Space.ten) {
                ForEach(DrillDecision.allCases, id: \.self) { decision in
                    ActionButton(title: decision.title, primary: visit.answer == decision.rawValue) {
                        visit.choose(decision.rawValue)
                    }
                    .allowsHitTesting(visit.answer == nil)
                }
            }
            if let answer = visit.answer {
                quiet(
                    "You chose \(DrillDecision(rawValue: answer)!.title.lowercased()). \(answerFeedback(question, answer: answer))"
                )
                CallAdviceView(advice: question.advice, quietLine: question.futureBetWarning)
                quiet("This compares the price now, without later bets.")
            } else {
                HStack {
                    hiddenNumber("Your chance to win")
                    hiddenNumber("Needed to call")
                }.padding(Theme.Space.panel).background(
                    Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            }
        }
    }
    private func answerFeedback(_ question: CallQuestion, answer: Int) -> String {
        if question.comparison.verdict == .close { return "Either answer counts." }
        if visit.question!.accepts(answer) { return "Correct." }
        return "Not this time. Compare the two numbers below."
    }
    private func answerBorder(correct: Bool, selected: Bool) -> Color {
        if correct { return Theme.azure }
        if selected { return Theme.primary }
        return Theme.border
    }
    private func hiddenNumber(_ label: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.small) {
            Text(label).font(Theme.font(Theme.TypeScale.tiny)).foregroundStyle(Theme.secondaryText)
            Text("—").font(Theme.number(Theme.TypeScale.number))
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("\(label), hidden until you answer")
    }
    private func cards(_ deal: DrillDeal) -> some View {
        heroCards(deal.hero, board: deal.board)
    }
    private func heroCards(_ hero: [Card], board: [Card]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.regular) {
            HStack(spacing: Theme.Space.regular) {
                Text("Your hand").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                ForEach(hero, id: \.self) { PlayingCard(card: $0) }
            }
            if !board.isEmpty {
                let streetLabel =
                    board.count == PokerRules.flopBoardCards
                    ? "Flop" : board.count == PokerRules.turnBoardCards ? "Turn" : "River"
                HStack(spacing: Theme.Space.regular) {
                    Text(streetLabel)
                        .font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(Theme.secondaryText)
                    ForEach(board, id: \.self) { PlayingCard(card: $0) }
                }
            }
        }
    }
    private func answers(_ labels: [String]) -> some View {
        VStack(spacing: Theme.Space.small) {
            ForEach(labels.indices, id: \.self) { index in
                let selected = visit.answer == index
                let correct = visit.answer != nil && visit.question?.accepts(index) == true
                Button {
                    visit.choose(index)
                } label: {
                    HStack(spacing: Theme.Space.regular) {
                        Text(labels[index]).font(
                            Theme.font(Theme.TypeScale.body, weight: selected ? .semibold : .regular))
                        Spacer()
                        if selected {
                            Text(correct ? "Your answer, correct" : "Your answer").font(
                                Theme.font(Theme.TypeScale.caption)
                            ).foregroundStyle(Theme.secondaryText)
                        } else if correct {
                            Text("Correct answer").font(Theme.font(Theme.TypeScale.caption)).foregroundStyle(
                                Theme.azure)
                        }
                        if correct { Image(systemName: "checkmark").foregroundStyle(Theme.azure) }
                    }.padding(.horizontal, Theme.Space.panel).frame(minHeight: Theme.Size.touch).contentShape(
                        Rectangle()
                    )
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.seat))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.seat).stroke(
                            answerBorder(correct: correct, selected: selected),
                            lineWidth: Theme.Space.hairline))
                    // Answered rows stop taking taps but are not dimmed: the result must stay easy to read.
                }.allowsHitTesting(visit.answer == nil)
                    .accessibilityLabel(
                        "\(labels[index])\(selected ? ", your answer" : "")\(correct ? ", correct" : "")"
                    )
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
    private func prompt(_ text: String) -> some View {
        Text(text).font(Theme.font(Theme.TypeScale.subtitle, weight: .semibold)).fixedSize(
            horizontal: false, vertical: true)
    }
    private func context(_ text: String) -> some View { explanation(text) }
    private func explanation(_ text: String) -> some View {
        Text(text).font(Theme.font()).lineSpacing(Theme.Space.tight).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.panel)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
    private func quiet(_ text: String) -> some View {
        Text(text).font(Theme.font(Theme.TypeScale.small)).foregroundStyle(Theme.secondaryText).fixedSize(
            horizontal: false, vertical: true)
    }
}
