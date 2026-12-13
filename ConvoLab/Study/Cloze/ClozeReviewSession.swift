import Foundation

@MainActor
@Observable
final class ClozeReviewSession {
    private(set) var prompt: ClozeFrozenPrompt?
    private(set) var busy = false
    private(set) var confirmedRating: ReviewRating?
    private(set) var unavailableRetry: (target: String, attempt: String)?
    private(set) var completed = false
    private(set) var completionMessage = "Review saved"
    var error: String?
    private var generation = 0
    private var accountGeneration: Int?
    private var lessonQuiz = false
    private var quizAnswerVisible = false

    var revealed: Bool { prompt?.event.revealedAt != nil && (!lessonQuiz || quizAnswerVisible) }

    func begin(card: StudyCard, practice: Bool, store: StudyStore, lesson: Bool = false, teaching: Bool = false) async {
        guard !busy else { return }
        busy = true
        prompt = nil
        confirmedRating = nil
        unavailableRetry = nil
        completed = false
        completionMessage = "Review saved"
        error = nil
        lessonQuiz = lesson && !teaching
        quizAnswerVisible = false
        let current = generation
        let account = store.accountActivationGeneration
        defer { if generation == current { busy = false } }
        do {
            var frozen = try await store.beginClozeReview(card: card, practice: practice, lesson: lesson)
            guard generation == current, store.accountActivationGeneration == account, !Task.isCancelled else { return }
            if teaching { frozen = try store.clozeStudy.outbox.reveal(targetID: frozen.targetID) }
            prompt = frozen
            accountGeneration = account
        } catch {
            guard generation == current, store.accountActivationGeneration == account else { return }
            recordFailure(error, card: card, store: store)
        }
    }

    private func recordFailure(_ failure: Error, card: StudyCard, store: StudyStore) {
        error = failure.localizedDescription
        guard lessonQuiz, let target = card.clozeTargetId,
              let retry = store.clozeLessonRetries[target], retry.cardId == card.reviewCardID,
              store.clozeStudy.outbox.state.prompts[target] == nil else { return }
        accountGeneration = store.accountActivationGeneration
        unavailableRetry = (target, retry.attemptId)
        error = "This example is unavailable. Your last rating is saved."
    }

    func reveal(store: StudyStore) throws {
        let frozen = try currentPrompt(store: store)
        prompt = try store.clozeStudy.outbox.reveal(targetID: frozen.targetID)
        quizAnswerVisible = true
    }

    func grade(_ rating: ReviewRating, store: StudyStore) throws -> ClozeLocalGradeResult {
        guard revealed else { throw ClozeProjectionError.invalidEvent }
        let frozen = try currentPrompt(store: store)
        let result = try store.gradeClozeReview(targetID: frozen.targetID, rating: rating, lessonQuiz: lessonQuiz)
        confirmedRating = rating
        completed = true
        generation += 1
        return result
    }

    func play(store: StudyStore, player: StudyAudioPlayer) async {
        do {
            let frozen = try currentPrompt(store: store)
            let surface: ClozePlaybackEvent.Surface = revealed ? .answer : .prompt
            let face = revealed ? frozen.card.presentation.back : frozen.card.presentation.front
            guard let remote = face.audioURL, let local = await store.playableMediaURL(for: remote) else { return }
            let current = try currentPrompt(store: store)
            guard current.event.id == frozen.event.id, !Task.isCancelled, !player.isBlockedByLongFormAudio else { return }
            try store.clozeStudy.outbox.recordPlayback(targetID: frozen.targetID, surface: surface)
            player.play(url: local, trackID: "cloze-\(frozen.event.attemptId)-\(surface.rawValue)")
        } catch { self.error = error.localizedDescription }
    }

    func close(store: StudyStore) throws {
        if let retry = unavailableRetry {
            guard accountGeneration == store.accountActivationGeneration,
                  store.clozeLessonRetries[retry.target]?.attemptId == retry.attempt,
                  store.clozeStudy.outbox.state.prompts[retry.target] == nil else { throw ClozeProjectionError.unavailable }
            try store.closeClozePrompt(targetID: retry.target)
        } else {
            let frozen = try currentPrompt(store: store)
            try store.closeClozePrompt(targetID: frozen.targetID)
        }
        stop()
    }

    func report(store: StudyStore) throws {
        let frozen = try currentPrompt(store: store)
        try store.reportClozeContext(targetID: frozen.targetID)
        completionMessage = "Example reported"
        completed = true
        stop()
    }

    func stop() {
        confirmedRating = nil
        unavailableRetry = nil
        generation += 1
        prompt = nil
        busy = false
    }

    private func currentPrompt(store: StudyStore) throws -> ClozeFrozenPrompt {
        guard !completed, accountGeneration == store.accountActivationGeneration, let prompt,
              store.clozeStudy.outbox.state.prompts[prompt.targetID]?.event.id == prompt.event.id else {
            throw ClozeProjectionError.unavailable
        }
        return prompt
    }
}
