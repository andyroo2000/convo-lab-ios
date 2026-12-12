import SwiftUI

struct CardEditorFieldSections: View {
    @Binding var draft: StudyCardDraft
    @Binding var inputs: CardEditorInputs
    let kind: StudyCardCreationKind
    @State private var selection: TextSelection?

    var body: some View {
        Section {
            switch kind {
            case .cloze:
                sentence
                field("Hint", placeholder: "Optional", text: $inputs.clozeHint)
            case .productionImage:
                field("Front hint", placeholder: "Leave blank for image only", text: $inputs.image.text)
                japaneseAnswer
            case .productionText:
                field("Prompt", placeholder: "Use the meaning", text: $inputs.recall.text)
                japaneseAnswer
            case .textRecognition, .audioRecognition:
                japaneseAnswer
            }

            field("Reading", placeholder: "Optional · 傘[かさ]", text: $draft.answerReading)
            field("Meaning", placeholder: "Meaning (optional)", text: $draft.answerMeaning)
                .accessibilityIdentifier("card-editor-answer-meaning")
            field("Notes", placeholder: "Optional", text: $draft.notes)
        }
    }

    private var japaneseAnswer: some View {
        field(japaneseLabel, placeholder: "Japanese answer", text: $draft.answerExpression)
    }

    private var japaneseLabel: String {
        switch kind {
        case .textRecognition: "Japanese"
        case .audioRecognition: "Transcript"
        default: "Japanese answer"
        }
    }

    private func field(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline.weight(.medium))
            TextField(placeholder, text: text, axis: .vertical)
                .lineLimit(1...6)
        }
    }

    private var sentence: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Sentence").font(.subheadline.weight(.medium))
                Spacer()
                Button("Bracket selection", action: bracketSelection)
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .disabled(selectedRange == nil || inputs.usesImportedMarkup)
                    .accessibilityHint("Select the words to hide in Sentence first.")
            }
            TextField("Sentence", text: $inputs.sentence, selection: $selection, axis: .vertical)
                .accessibilityIdentifier("card-editor-sentence")
                .lineLimit(2...6)
                .disabled(inputs.usesImportedMarkup)
                .onDisappear { selection = nil }
            if inputs.usesImportedMarkup {
                Text("This imported sentence uses special formatting. You can still edit the other fields.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if inputs.sentence.isEmpty || inputs.hasValidSentence {
                Text("Put [brackets] around the part to hide.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Mark at least one word with a complete pair of brackets.")
                    .font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private var selectedRange: Range<String.Index>? {
        guard case let .selection(range) = selection?.indices, !range.isEmpty,
              range.upperBound <= inputs.sentence.endIndex else { return nil }
        let target = inputs.sentence[range]
        guard String(target).nilIfTrimmedEmpty != nil, !target.contains("["), !target.contains("]")
        else { return nil }
        return range
    }

    private func bracketSelection() {
        guard let range = selectedRange else { return }
        let target = inputs.sentence[range]
        selection = nil
        inputs.sentence.replaceSubrange(range, with: "[\(target)]")
    }
}

struct CardEditorOptions: View {
    @Binding var draft: StudyCardDraft
    @Binding var inputs: CardEditorInputs
    let kind: StudyCardCreationKind

    var body: some View {
        Section {
            if kind != .cloze, kind != .audioRecognition {
                DisclosureGroup("Front options") {
                    switch kind {
                    case .textRecognition:
                        TextField("Custom front", text: $inputs.read.text, axis: .vertical)
                        promptDetails($inputs.read)
                    case .productionText:
                        promptDetails($inputs.recall)
                    case .productionImage:
                        imageOptions
                    default:
                        EmptyView()
                    }
                }
            }
            if kind != .cloze {
                DisclosureGroup(hasExample ? "Edit example" : "Add example") {
                    TextField("Japanese example", text: $draft.sentenceJapanese, axis: .vertical)
                    TextField("English example", text: $draft.sentenceEnglish, axis: .vertical)
                }
            }
        }
    }

    private var hasExample: Bool {
        !draft.sentenceJapanese.isEmpty || !draft.sentenceEnglish.isEmpty
    }

    @ViewBuilder
    private func promptDetails(_ prompt: Binding<CardEditorInputs.Prompt>) -> some View {
        TextField("Front reading", text: prompt.reading, axis: .vertical)
        TextField("Front hint", text: prompt.hint, axis: .vertical)
    }

    @ViewBuilder
    private var imageOptions: some View {
        if inputs.image.hint.isEmpty || StudyCardPresentation.visualLabels.contains(inputs.image.hint) {
            Picker("Part of speech", selection: $inputs.image.hint) {
                Text("None").tag("")
                ForEach(StudyCardPresentation.visualLabels, id: \.self) { Text($0).tag($0) }
            }
        } else {
            TextField("Additional hint", text: $inputs.image.hint, axis: .vertical)
        }
        if !inputs.image.reading.isEmpty {
            TextField("Front reading", text: $inputs.image.reading, axis: .vertical)
        }
    }
}
