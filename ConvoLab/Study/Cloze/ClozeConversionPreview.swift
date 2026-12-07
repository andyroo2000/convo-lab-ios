import SwiftUI

struct ClozeConversionPreview: View {
    let session: ClozeConversionSession
    let plan: ClozeConversionPlan
    let player: StudyAudioPlayer

    var body: some View {
        Section("Conversion preview") {
            Text(plan.definition.label).font(.title2)
            Text(plan.definition.reading)
            Text(plan.definition.sense)
            Text("\(plan.definition.contexts.count) contexts will share one production schedule.")
            Text("\(plan.definition.retireProductionCardIds.count) duplicate production schedules will retire.")
            if let anchor = plan.cards.first(where: { $0.id == plan.definition.productionCardId }) {
                Text("Kept schedule: \(anchor.studyStatus)")
                if let due = anchor.dueAt { Text("Due \(due.formatted())") }
            }
            Text("Review history, book chapters, priorities, and manual suspension are preserved. Recognition retirement can be changed in this word’s settings.")
        }
        ForEach(plan.definition.contexts) { context in
            ClozeContextPreviewView(content: context.content, store: session.store,
                play: { Task { await session.play(context.content, player: player) } }, reveal: { true })
        }
        Section("Recognition practice") {
            ForEach(plan.definition.recognitionCardIds, id: \.self) { id in
                VStack(alignment: .leading) {
                    if let card = session.pending?.sourceCards.first(where: { $0.reviewCardID == id }) {
                        Text(ClozeConversionSource.label(card))
                    }
                    Text((plan.definition.roles[id] ?? .comprehension).title).font(.caption)
                }
            }
        }
        Section {
            Text("This preview counts as exposure when you convert. Related reviews will wait for the configured separation period.").font(.caption)
            Button("Convert these cards") { Task { await session.apply() } }
        }
    }
}

extension ClozeConversionSession {
    func play(_ content: ClozeContextContent, player: StudyAudioPlayer) async {
        await perform {
            guard let id = content.audioAssetID, let remote = store.api.sameOriginResourceURL("/api/media-assets/\(id)/content") else { return }
            await store.mediaCache.prepare(urls: [remote], category: "cloze-conversion-preview")
            try ensureActive()
            guard !player.isBlockedByLongFormAudio, let local = store.mediaCache.localURL(for: remote) else {
                throw ClozeConversionError(message: "The complete sentence audio is unavailable. Retry when connected.")
            }
            // The target does not exist yet. Apply records the latest preview time
            // atomically with conversion; uncertain apply hides these source views.
            let track = "conversion-\(id)"
            previewTrackID = track
            player.play(url: local, trackID: track)
        }
    }
}
