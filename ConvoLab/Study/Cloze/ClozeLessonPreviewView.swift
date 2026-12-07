import SwiftUI

struct ClozeLessonPreviewView<Navigation: View>: View {
    let store: StudyStore
    let player: StudyAudioPlayer
    let card: StudyCard
    @ViewBuilder let navigation: (Bool) -> Navigation
    @State private var session = ClozeReviewSession()

    var body: some View {
        VStack(spacing: 16) {
            if let prompt = session.prompt {
                StudyWashiCard(centered: true) {
                    StudySessionAnswer(face: prompt.card.presentation.back, store: store)
                }
                if prompt.card.presentation.back.audioURL != nil {
                    Button("Play audio", systemImage: "speaker.wave.2.fill") {
                        Task { await session.play(store: store, player: player) }
                    }
                    .disabled(player.isBlockedByLongFormAudio || session.busy)
                }
            } else if session.busy {
                ProgressView("Preparing lesson…")
            } else {
                Button("Retry lesson") { Task { await begin() } }
            }
            if let error = session.error { Text(error).foregroundStyle(.red) }
            navigation(session.revealed && !session.busy)
        }
        .task(id: card.id) { await begin() }
        .onDisappear { session.stop(); player.stop() }
    }

    private func begin() async {
        await session.begin(card: card, practice: false, store: store, lesson: true, teaching: true)
    }
}
