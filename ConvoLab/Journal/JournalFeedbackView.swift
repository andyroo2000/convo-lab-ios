import SwiftUI

struct JournalFeedbackView: View {
    let model: JournalEntryModel
    let knownKanji: Set<Character>
    let followUp: Bool
    let nested: Bool
    @Environment(\.journalShowEntries) private var showEntries
    @State private var voice = JournalVoiceSelection()
    @State private var choosingVoice = false
    @AppStorage private var version: JournalVersion
    @State private var document: JournalDocumentModel

    init(model: JournalEntryModel, knownKanji: Set<Character>, followUp: Bool = true, nested: Bool = false) {
        _version = AppStorage(wrappedValue: .draft, JournalVersion.preferenceKey(owner: model.store.storage.directory.lastPathComponent, entry: model.id))
        self.followUp = followUp
        self.nested = nested
        self.model = model
        self.knownKanji = knownKanji
        _document = State(initialValue: JournalDocumentModel(entry: model))
    }
    @ViewBuilder private func introduction(_ result: JournalFeedback) -> some View {
        if !nested {
            JournalFirstResult(owner: model.store.storage.directory.lastPathComponent, segments: result.segments)
                .id(model.id)
        }
    }

    var body: some View {
        if let analysis = model.analysis, let result = analysis.result {
            VStack(alignment: .leading, spacing: 0) {
                introduction(result)
                if version == .draft {
                    JournalEntryToolbar(version: $version, analysis: analysis, voice: voice, choosingVoice: $choosingVoice)
                    JournalPaper(draft: model.draft, reply: nested) {
                        JournalHighlights(segments: result.segments, knownKanji: knownKanji, document: document, sourceID: analysis.id)
                    }
                    if let reply = analysis.currentReply, let feedback = reply.result {
                        JournalPaper(reply: true) {
                            JournalHighlights(segments: feedback.segments, knownKanji: knownKanji, document: document, sourceID: reply.id)
                        }
                    }
                } else {
                    JournalCorrectedView(document: document, analysis: analysis, knownKanji: knownKanji, voice: voice, choosingVoice: $choosingVoice, version: $version, paperReply: nested)
                }
                if followUp { JournalFollowUpView(entry: model, knownKanji: knownKanji).id(analysis.id) }
            }
                .environment(\.journalShowEntries, nested ? nil : showEntries)
                .onChange(of: version) { choosingVoice = false }
                .task(id: "\(model.id):\(analysis.id):\(analysis.replyRevision ?? 0)") {
                    await voice.load(entryID: model.id, analysis: analysis, service: model.store.service,
                        snapshotURL: model.store.storage.directory.appendingPathComponent("narrator-\(model.id).json"))
                }
                .onDisappear { voice.cancel() }
        }
    }
}

private struct JournalFirstResult: View {
    let owner: String
    let segments: [JournalSegment]
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if visible {
                Text("Draft shows your original writing. Optional suggestions are alternatives you can skip.")
                if segments.contains(where: { $0.kind.isHighlighted }) {
                    Text("Tap the first highlight in Draft to see why your tutor suggested a change.")
                }
                Text("Open Final to listen to the revised text, or reply to your tutor below. Adjust feedback for new entries in Tutor preferences.")
                Button("Got it") { visible = false }.buttonStyle(.bordered)
                    .accessibilityLabel("Dismiss feedback guide")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .font(.callout)
        .padding(.vertical, visible ? 12 : 0)
        .onAppear {
            let key = "journal.feedbackIntro.\(owner)"
            guard !UserDefaults.standard.bool(forKey: key) else { return }
            visible = true
            UserDefaults.standard.set(true, forKey: key)
        }
    }
}
