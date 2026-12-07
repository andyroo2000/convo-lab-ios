import SwiftUI

struct ClozeContextSourcePicker: View {
    let session: ClozeContextEditorSession
    @State private var query = ""
    @State private var source: StudyCard?
    @State private var sameSense = false
    @State private var matchingAudio = false

    var body: some View {
        Section("Use an existing card") {
            TextField("Search your cards", text: $query)
                .onSubmit { Task { await session.search(query) } }
            Button("Find cards") { Task { await session.search(query) } }
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(session.searchResults) { card in
                Button {
                    source = card
                    sameSense = false
                    matchingAudio = false
                } label: {
                    VStack(alignment: .leading) {
                        Text(card.promptText)
                        Text(card.answerText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let source {
                Text("Selected: \(source.promptText)").font(.caption)
                Toggle("This example uses the same word and sense", isOn: $sameSense)
                Toggle("Reuse its audio: it matches the complete sentence", isOn: $matchingAudio)
                Button("Copy as context") { Task { await session.copy(source, audioMatches: matchingAudio) } }
                    .disabled(!sameSense)
                Text("The source card keeps its schedule and review history.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(session.locked)
    }
}
