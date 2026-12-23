import SwiftUI

@MainActor
@Observable
final class StudyLessonPlayback {
    private(set) var request: Task<Void, Never>?
    private(set) var unavailable = false

    func play(card: StudyCard, session: ClozeReviewSession, store: StudyStore, player: StudyAudioPlayer) {
        guard request == nil, !player.isBlockedByLongFormAudio else { return }
        let generation = store.accountActivationGeneration
        request = Task {
            defer { if !Task.isCancelled { request = nil } }
            guard !Task.isCancelled, generation == store.accountActivationGeneration else { return }
            if card.requiresClozeAttempt {
                await session.play(store: store, player: player)
            } else if let url = card.audioURL {
                // Recheck the cache at tap time so a failed lesson download can recover in place.
                let local = await store.playableMediaURL(for: url)
                guard !Task.isCancelled, generation == store.accountActivationGeneration else { return }
                unavailable = local == nil
                if let local { player.play(url: local, trackID: Self.trackID(for: card)) }
            }
        }
    }

    static func trackID(for card: StudyCard) -> String {
        "study-lesson-\(card.id)"
    }

    func stop(player: StudyAudioPlayer) {
        request?.cancel()
        request = nil
        unavailable = false
        player.stop()
    }
}

struct StudyCardImage: View {
    let remoteURL: URL
    let accessibilityLabel: String
    let store: StudyStore

    @State private var image: UIImage?
    @State private var didAttemptLoad = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 280)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityLabel(accessibilityLabel)
            } else if !didAttemptLoad {
                ProgressView()
                    .accessibilityLabel("Loading study image")
            } else {
                Label("Image unavailable offline", systemImage: "photo.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: remoteURL) {
            didAttemptLoad = false
            image = nil
            let localURL = await store.playableMediaURL(for: remoteURL)
            guard !Task.isCancelled else { return }
            image = localURL.flatMap {
                UIImage(contentsOfFile: $0.path)
            }
            didAttemptLoad = true
        }
    }
}
