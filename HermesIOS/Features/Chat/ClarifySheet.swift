import Observation
import SwiftUI

// MARK: - Question

/// One structured question the agent asks mid-turn.
struct ClarifyQuestion: Identifiable, Hashable {
    var id: String = UUID().uuidString
    var prompt: String
    var choices: [String] = []
    var allowsCustomAnswer: Bool = true

    /// The letter badge a choice button carries.
    static func letter(for index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard index < letters.count else { return "\(index + 1)" }
        return String(letters[index])
    }
}

// MARK: - Model

/// The questions waiting for an answer, and the answers given so far.
///
/// A picked choice and a typed answer are kept apart: the letter buttons and
/// the free-text field are two ways of filling the same slot, so the last one
/// the user touched wins without the other field being overwritten.
@Observable
final class ClarifyModel {
    /// The gateway's id for this prompt — the key its answers are sent with.
    var promptID: String = ""
    var questions: [ClarifyQuestion] = []
    var choices: [String: String] = [:]
    var drafts: [String: String] = [:]
    var isSubmitting: Bool = false
    var errorMessage: String?

    var hasQuestions: Bool { !questions.isEmpty }

    var answeredCount: Int {
        questions.filter { isAnswered(questionID: $0.id) }.count
    }

    /// Every question has an answer — the confirm bar lights up.
    var isComplete: Bool { hasQuestions && answeredCount == questions.count }

    func select(questionID: String, choice: String) {
        choices[questionID] = choice
    }

    func setDraft(questionID: String, text: String) {
        drafts[questionID] = text
    }

    func selectedChoice(questionID: String) -> String? {
        choices[questionID]
    }

    /// The effective answer for a question: the picked choice wins over the
    /// typed text.
    func answer(questionID: String) -> String {
        if let choice = choices[questionID], !choice.isEmpty { return choice }
        return (drafts[questionID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func isAnswered(questionID: String) -> Bool {
        !answer(questionID: questionID).isEmpty
    }

    /// The answers to hand to the gateway, keyed by question id.
    var resolvedAnswers: [String: String] {
        questions.reduce(into: [String: String]()) { result, question in
            result[question.id] = answer(questionID: question.id)
        }
    }

    /// Replace the whole set with the questions of one gateway prompt.
    func load(promptID: String, questions incoming: [(id: String, prompt: String, choices: [String])]) {
        self.promptID = promptID
        questions = incoming.map { ClarifyQuestion(id: $0.id, prompt: $0.prompt, choices: $0.choices) }
        choices = [:]
        drafts = [:]
        errorMessage = nil
        isSubmitting = false
    }
}

// MARK: - Sheet

/// The agent stopped to ask you something.
///
/// Present it with `.sheet { ClarifySheet(model: clarify) }`.
struct ClarifySheet: View {
    @State private var localModel = ClarifyModel()

    var model: ClarifyModel?
    var onConfirm: ([String: String]) -> Void = { _ in }
    var onSkip: () -> Void = {}

    var body: some View {
        ClarifySheetBody(
            model: model ?? localModel,
            onConfirm: onConfirm,
            onSkip: onSkip
        )
    }
}

// MARK: - Body

private struct ClarifySheetBody: View {
    @Bindable var model: ClarifyModel

    var onConfirm: ([String: String]) -> Void
    var onSkip: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ChatSheetScaffold(
            title: "Hermes 有問題想問你",
            subtitle: "回答之後，這個回合就會繼續往下走。",
            accent: Primitive.blue
        ) {
            if let error = model.errorMessage {
                InlineBanner(kind: .error, title: "送出失敗", message: error)
            }

            if model.hasQuestions {
                ForEach(Array(model.questions.enumerated()), id: \.element.id) { index, question in
                    questionBlock(question, index: index)
                }
            } else {
                EmptyStateView(
                    systemImage: "questionmark.circle.fill",
                    title: "沒有需要回答的問題",
                    message: "代理目前沒有向你提出問題。"
                )
            }
        } footer: {
            if model.hasQuestions {
                confirmBar
            }
        }
    }

    // MARK: Pieces

    private func questionBlock(_ question: ClarifyQuestion, index: Int) -> some View {
        SurfaceCard(radius: Metrics.radiusSurface) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("問題 \(index + 1)")
                        .sectionLabel()
                    Spacer(minLength: 8)
                    if model.isAnswered(questionID: question.id) {
                        StatusChip(text: "已回答", kind: .running)
                    }
                }

                Text(question.prompt)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if !question.choices.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(Array(question.choices.enumerated()), id: \.offset) { choiceIndex, choice in
                            choiceButton(
                                question: question,
                                letter: ClarifyQuestion.letter(for: choiceIndex),
                                text: choice,
                                isSelected: model.selectedChoice(questionID: question.id) == choice
                            )
                        }
                    }
                }

                if question.allowsCustomAnswer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("其他答案")
                            .sectionLabel()
                        TextField(
                            "用你自己的話回答…",
                            text: draftBinding(for: question.id),
                            axis: .vertical
                        )
                        .font(Typo.field)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1...5)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                .fill(Palette.sunken)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                        }
                    }
                }
            }
        }
    }

    private func choiceButton(
        question: ClarifyQuestion,
        letter: String,
        text: String,
        isSelected: Bool
    ) -> some View {
        Button {
            model.select(questionID: question.id, choice: text)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(letter)
                    .font(Typo.chip)
                    .foregroundStyle(isSelected ? Color.white : Palette.textSecondary)
                    .frame(width: 24, height: 24)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                            .fill(isSelected ? Primitive.blue : Palette.fill8)
                    }

                Text(text)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Primitive.blue)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(isSelected ? Primitive.blue.opacity(0.10) : Palette.elevated)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .strokeBorder(
                        isSelected ? Primitive.blue.opacity(0.45) : Palette.separator,
                        lineWidth: Metrics.hairline
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("選項 \(letter)：\(text)")
    }

    private var confirmBar: some View {
        ChatSheetFooter {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("已回答 \(model.answeredCount) / \(model.questions.count)")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                    if !model.isComplete {
                        Text("每個問題都要回答")
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                Spacer(minLength: 8)

                Button("略過") {
                    onSkip()
                    dismiss()
                }
                .font(Typo.ui).fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .buttonStyle(.plain)

                PrimaryButton(
                    title: "送出答案",
                    systemImage: "paperplane.fill",
                    accent: Primitive.blue,
                    isLoading: model.isSubmitting,
                    isEnabled: model.isComplete
                ) {
                    confirm()
                }
                .frame(maxWidth: 180)
            }
        }
    }

    // MARK: Actions

    private func draftBinding(for questionID: String) -> Binding<String> {
        Binding(
            get: { model.drafts[questionID] ?? "" },
            set: { model.setDraft(questionID: questionID, text: $0) }
        )
    }

    private func confirm() {
        guard model.isComplete else { return }
        model.isSubmitting = true
        onConfirm(model.resolvedAnswers)
        model.isSubmitting = false
        dismiss()
    }
}
