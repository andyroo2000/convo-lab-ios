import SwiftUI

struct ClozeStudyReviewView<Navigation: View>: View {
    let store: StudyStore
    let player: StudyAudioPlayer
    let card: StudyCard
    let practice: Bool
    var lesson = false
    let progress: StudyCardProgress
    let queueCounts: StudyQueueCountsView
    @ViewBuilder var navigation: Navigation
    let completed: (ClozeLocalGradeResult, ReviewRating) -> Void
    var editingChanged: (Bool) -> Void = { _ in }
    @State private var session = ClozeReviewSession()
    @State private var editing = false
    @State private var confirmsRecovery = false
    @State private var recovering = false

    private var controlsDisabled: Bool {
        session.busy || recovering || session.confirmedRating != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            StudyReviewHeader(progress: progress, queueCounts: queueCounts) {
                navigation
            } actions: {
                if session.revealed {
                    ClozeReviewEditButton(session: session, store: store, player: player,
                                          presented: $editing, editingChanged: editingChanged)
                        .disabled(controlsDisabled)
                }
                menu.disabled(controlsDisabled)
                if let recording = session.recording, recording.surface == .answer {
                    StudyAnswerReplayButton(player: player, trackID: recording.trackID,
                                            unavailable: session.audioUnavailable) {
                        replay(recording)
                    }
                    .disabled(controlsDisabled)
                }
            }
            VStack(spacing: 10) {
                reviewContent
                if let error = session.error {
                    Text(error).font(.callout).foregroundStyle(.red)
                } else if session.audioUnavailable {
                    Text("Audio is not available offline.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding()
            .disabled(controlsDisabled)
        }
        .task(id: card.id) { await begin() }
        .onDisappear { session.stop(); player.stop() }
        .confirmationDialog("Recover stored reviews?", isPresented: $confirmsRecovery, titleVisibility: .visible) {
            Button("Preserve local copy and reload", role: .destructive) { recover() }
        } message: {
            Text("A backup of all local cloze reviews will be kept. Unsynced reviews in that backup will need manual recovery; your server history stays intact.")
        }
    }

    @ViewBuilder
    private var reviewContent: some View {
        if let prompt = session.prompt {
            if practice { Text("Practice only · schedule unchanged").font(.caption) }
            StudyWashiCard(centered: true) {
                if session.revealed {
                    StudySessionAnswer(face: prompt.card.presentation.back, store: store)
                } else {
                    promptFace(prompt.card.presentation.front)
                }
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
    }

    private var menu: some View {
        Menu {
            if session.revealed {
                Button("Edit card", systemImage: "pencil") { editing = true }
            }
            if session.prompt?.event.contextId != nil {
                Button("Problem with this example", systemImage: "flag") { report() }
            }
            if session.prompt != nil {
                Button("Close this review", systemImage: "xmark.circle") { close() }
            }
            Button("Retry sync", systemImage: "arrow.clockwise") { flush() }
            Button("Recover stored reviews…", systemImage: "externaldrive.badge.exclamationmark") { confirmsRecovery = true }
        } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
        .accessibilityLabel("Review actions")
    }

    private func promptFace(_ face: StudyCardPresentation.Face) -> some View {
        StudyPromptFace(face: face, store: store, showsReplay: face.isMediaLed && face.audioURL != nil) {
            if let recording = session.recording, recording.surface == .prompt {
                StudyPromptReplayButton(player: player, trackID: recording.trackID) {
                    replay(recording)
                }
            }
        }
    }

    private func replay(_ recording: ClozeReviewSession.Recording) {
        Task {
            guard recording == session.recording else { return }
            await session.play(store: store, player: player)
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
        guard !Task.isCancelled, let frozen = session.prompt?.card else { return }
        if frozen.shouldAutoplayPromptAudio, !session.revealed {
            await session.play(store: store, player: player)
        } else if let answer = frozen.presentation.back.audioURL {
            // Warm the selected sentence without recording a playback or revealing it.
            _ = await store.playableMediaURL(for: answer)
        }
    }

    private func reveal() {
        player.stop()
        do {
            try session.reveal(store: store)
            if let recording = session.recording { replay(recording) }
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
