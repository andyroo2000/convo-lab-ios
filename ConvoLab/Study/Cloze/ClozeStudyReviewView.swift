import SwiftUI

struct ClozeStudyReviewView: View {
    let store: StudyStore
    let player: StudyAudioPlayer
    let card: StudyCard
    let practice: Bool
    var lesson = false
    let queueCounts: StudyQueueCountsView
    let completed: (ClozeLocalGradeResult, ReviewRating) -> Void
    @State private var session = ClozeReviewSession()
    @State private var confirmsRecovery = false
    @State private var recovering = false

    var body: some View {
        VStack(spacing: 16) {
            header
            if let prompt = session.prompt {
                if practice { Text("Practice only · schedule unchanged").font(.caption) }
                StudyWashiCard(centered: true) {
                    if session.revealed {
                        StudySessionAnswer(face: prompt.card.presentation.back, store: store)
                    } else {
                        promptFace(prompt.card.presentation.front)
                    }
                }
                if audioURL != nil {
                    Button("Play audio", systemImage: "speaker.wave.2.fill") {
                        Task { await session.play(store: store, player: player) }
                    }
                    .disabled(player.isBlockedByLongFormAudio)
                }
                if session.revealed { grades } else {
                    Button("Reveal answer") { reveal() }.buttonStyle(StudyRevealButtonStyle())
                }
            } else if session.completed {
                Text(session.completionMessage).foregroundStyle(.secondary)
            } else if session.busy {
                ProgressView("Preparing review…")
            } else {
                Button("Retry review") { Task { await begin() } }
                if session.unavailableRetry != nil {
                    Button("Skip this example") { close() }
                }
            }
            if let error = session.error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
        }
        .disabled(session.busy || recovering || session.confirmedRating != nil)
        .task(id: card.id) { await begin() }
        .onDisappear { session.stop(); player.stop() }
        .confirmationDialog("Recover stored reviews?", isPresented: $confirmsRecovery, titleVisibility: .visible) {
            Button("Preserve local copy and reload", role: .destructive) { recover() }
        } message: {
            Text("A backup of all local cloze reviews will be kept. Unsynced reviews in that backup will need manual recovery; your server history stays intact.")
        }
    }

    private var header: some View {
        HStack {
            Text("Rotating review").font(.caption).foregroundStyle(.secondary)
            if lesson { queueCounts }
            Spacer()
            Menu {
                if session.prompt?.event.contextId != nil {
                    Button("Problem with this example", systemImage: "flag") { report() }
                }
                if session.prompt != nil {
                    Button("Close this review", systemImage: "xmark.circle") { close() }
                }
                Button("Retry sync", systemImage: "arrow.clockwise") { flush() }
                Button("Recover stored reviews…", systemImage: "externaldrive.badge.exclamationmark") { confirmsRecovery = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("Review actions")
        }
    }

    private var audioURL: URL? {
        guard let card = session.prompt?.card else { return nil }
        return session.revealed ? card.presentation.back.audioURL : card.presentation.front.audioURL
    }

    private func promptFace(_ face: StudyCardPresentation.Face) -> some View {
        VStack(spacing: 18) {
            if let image = face.imageURL {
                StudyCardImage(remoteURL: image, accessibilityLabel: "Study prompt", store: store)
            }
            if !face.isMediaLed {
                if let heading = face.heading { StudyReadingHeading(text: heading, knownKanji: store.knownKanji) }
                if let text = face.supportingText { Text(text).font(.title2) }
            }
        }
    }

    private var grades: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: 8) {
            ForEach(ReviewRating.allCases, id: \.rawValue) { rating in
                Button(rating.rawValue.capitalized) { grade(rating) }
                    .buttonStyle(StudyWashiGradeButtonStyle(rating: rating, selected: session.confirmedRating == rating))
                    .accessibilityAddTraits(session.confirmedRating == rating ? .isSelected : [])
            }
        }
    }

    private func begin() async {
        await session.begin(card: card, practice: practice, store: store, lesson: lesson)
        guard session.prompt?.card.shouldAutoplayPromptAudio == true, !session.revealed else { return }
        await session.play(store: store, player: player)
    }

    private func reveal() {
        player.stop()
        do {
            try session.reveal(store: store)
            Task { await session.play(store: store, player: player) }
        } catch { session.error = error.localizedDescription }
    }

    private func grade(_ rating: ReviewRating) {
        player.stop()
        do {
            let result = try session.grade(rating, store: store)
            completed(result, rating)
            flush()
        } catch { session.error = error.localizedDescription }
    }

    private func close() {
        player.stop()
        do { try session.close(store: store); flush() }
        catch { session.error = error.localizedDescription }
    }

    private func report() {
        player.stop()
        do { try session.report(store: store); flush() }
        catch { session.error = error.localizedDescription }
    }

    private func recover() {
        player.stop()
        recovering = true
        Task {
            defer { recovering = false }
            do {
                try await store.recoverClozeReviews()
                session.stop()
                await begin()
            } catch { session.error = error.localizedDescription }
        }
    }

    private func flush() {
        Task {
            do { try await store.flushClozeReviews() }
            catch { store.markOutboxRetryNeeded(for: error) }
        }
    }
}
