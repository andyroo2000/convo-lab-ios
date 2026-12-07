import SwiftUI

struct ClozeContextFields: View {
    let session: ClozeContextEditorSession
    let content: ClozeContextContent
    @State private var answer = ""
    @State private var occurrence = 1

    var body: some View {
        Section("Sentence and answer") {
            TextField("Complete Japanese sentence", text: text(\.sentence), axis: .vertical)
            TextField("Word or phrase to hide", text: $answer)
            Stepper("Occurrence \(occurrence)", value: $occurrence, in: 1...30)
            Button("Select this occurrence") {
                var next = session.selected?.content ?? content
                if next.selectOccurrence(answer, at: occurrence - 1) { session.edit(next) }
                else { session.error = "That occurrence is not in the sentence." }
            }
            if let expected = content.expectedAnswer { Text("Hidden answer: \(expected)").font(.caption) }
            TextField("Short meaning cue (optional)", text: optional(\.cue))
            TextField("Accepted alternatives, one per line", text: alternatives, axis: .vertical)
        }
        .onAppear { answer = content.expectedAnswer ?? "" }
        Section("Reading and meaning") {
            TextField("Full sentence with bracket furigana", text: optional(\.reading), axis: .vertical)
            TextField("English sentence translation", text: optional(\.translation), axis: .vertical)
            TextField("Source reference", text: optional(\.sourceReference), axis: .vertical)
        }
        Section("Sentence audio") {
            Picker("Voice", selection: optional(\.voiceID)) {
                Text("Default voice").tag("")
                ForEach(StudyAnswerVoice.japanese) { voice in Text(voice.pickerLabel).tag(voice.id) }
            }
            TextField("Pronunciation override (optional)", text: optional(\.pronunciation), axis: .vertical)
            Text("Audio and furigana belong to this sentence. Save and generate them before publishing.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func text(_ key: WritableKeyPath<ClozeContextContent, String>) -> Binding<String> {
        Binding(get: { content[keyPath: key] }, set: { value in
            var next = session.selected?.content ?? content
            next[keyPath: key] = value
            if key == \.sentence { next.blankStart = nil; next.blankLength = nil; next.audioAssetID = nil }
            session.edit(next)
        })
    }

    private func optional(_ key: WritableKeyPath<ClozeContextContent, String?>) -> Binding<String> {
        Binding(get: { content[keyPath: key] ?? "" }, set: { value in
            var next = session.selected?.content ?? content
            next[keyPath: key] = value.isEmpty ? nil : value
            if key == \.voiceID || key == \.pronunciation { next.audioAssetID = nil }
            session.edit(next)
        })
    }

    private var alternatives: Binding<String> {
        Binding(get: { (content.acceptedAnswers ?? []).joined(separator: "\n") }, set: { value in
            var next = session.selected?.content ?? content
            // Preserve the trailing empty line while typing the next alternative.
            next.acceptedAnswers = value.components(separatedBy: .newlines)
            session.edit(next)
        })
    }
}
