import SwiftUI

struct ClozeConversionForm: View {
    @Bindable var session: ClozeConversionSession
    @State private var query = ""

    var body: some View {
        Section {
            Text("Select cards for one word and meaning, including every card in any existing learning path. Each cloze becomes a context. Complete missing readings, translations, or full-sentence audio in the card editor first.")
        }
        Section("Find cards") {
            TextField("Search cards", text: $query).onSubmit { Task { await session.search(query) } }
            Button("Search") { Task { await session.search(query) } }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(session.results) { card in
                Button { add(card) } label: {
                    VStack(alignment: .leading) {
                        Text(ClozeConversionSource.label(card))
                        Text(card.cardType).font(.caption).foregroundStyle(.secondary)
                    }
                }.disabled(session.choices.cards.contains(where: { $0.reviewCardID == card.reviewCardID }))
            }
            if session.nextCursor != nil {
                Button("Load more") { Task { await session.search(session.searchQuery, more: true) } }
            }
        }
        ForEach(session.choices.cards) { card in
            ClozeConversionCardChoice(card: card, choices: $session.choices)
        }
        Section("Word and meaning") {
            TextField("Word or expression", text: $session.choices.label)
            TextField("Word reading", text: $session.choices.reading)
            TextField("Meaning for this word", text: $session.choices.sense)
            TextField("Study time zone", text: $session.choices.timeZone).textInputAutocapitalization(.never)
        }.onChange(of: metadata) { _, _ in session.choices.confirmed = false }
        Section {
            Toggle("All cards test this word and meaning; each cloze audio matches the complete sentence", isOn: $session.choices.confirmed)
            Button("Preview conversion") { Task { await session.start() } }.disabled(!session.choices.ready)
        }
    }

    private var metadata: [String] { [session.choices.label, session.choices.reading, session.choices.sense, session.choices.timeZone] }

    private func add(_ card: StudyCard) {
        guard !session.choices.cards.contains(where: { $0.reviewCardID == card.reviewCardID }) else { return }
        session.choices.cards.append(card)
        session.choices.confirmed = false
    }
}

private struct ClozeConversionCardChoice: View {
    let card: StudyCard
    @Binding var choices: ClozeConversionChoices

    var body: some View {
        Section {
            Text(ClozeConversionSource.label(card))
            Text(card.state.queueState).font(.caption)
            if let due = card.state.dueAt { Text("Due \(due.formatted())").font(.caption) }
            if card.cardType == "cloze" {
                Button {
                    choices.anchorID = card.reviewCardID
                    choices.confirmed = false
                } label: {
                    Label("Keep this production schedule", systemImage: choices.anchorID == card.reviewCardID ? "checkmark.circle.fill" : "circle")
                }
            } else {
                Picker("Recognition practice", selection: Binding(get: { choices.roles[card.reviewCardID] ?? .comprehension }, set: {
                    choices.roles[card.reviewCardID] = $0
                    choices.confirmed = false
                })) {
                    ForEach(ClozeConversionRole.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Button("Remove from selection", role: .destructive) {
                choices.cards.removeAll { $0.reviewCardID == card.reviewCardID }
                choices.confirmed = false
            }
        }
    }
}
