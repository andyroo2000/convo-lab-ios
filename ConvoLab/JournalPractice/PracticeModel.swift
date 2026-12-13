import Foundation
import Observation
import SwiftUI

@MainActor @Observable
final class PracticeModel {
    nonisolated deinit {}
    let service: JournalService
    let entryID: String
    let analysisID: String
    private let directory: URL
    private let persistence: PracticePersistence
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var preparing: Task<PracticeSession, Error>?
    private var attemptedWarmup = false
    private var warmedID: String?
    var introduction = PracticeIntroduction.settled
    private(set) var history = PracticeHistory()
    private(set) var loaded = false
    var session: PracticeSession?
    var draft = PracticeDraft()
    var selected = Set<String>()
    var error: String? { didSet { if error != nil { arrival = nil; introduction = .settled } } }
    var arrival: PracticeArrival? {
        didSet { if oldValue?.nextStep != arrival?.nextStep { schedulePresentation() } }
    }
    @ObservationIgnored private var presentation: Task<Void, Never>?
    @ObservationIgnored var animatesReplies = false
    var sending = false
    var tutorAvatar: String?
    var narratorAvatar: String?
    var asking = false

    init(entry: JournalEntryModel, analysis: JournalAnalysis) {
        service = entry.store.service; entryID = entry.id; analysisID = analysis.id
        directory = entry.store.storage.directory
        persistence = PracticePersistence(storage: PracticeStorage(directory: entry.store.storage.directory, entryID: entry.id, analysisID: analysis.id))
    }
    var busy: Bool { !loaded || sending || session?.busy == true || draft.pending != nil || arrival?.holding == true }
    var step: String {
        let question = session?.state.turns.last { $0.kind == "question" }?.id ?? "teaching"
        return "\(session?.state.topicIndex ?? 0):\(question):\(asking)"
    }
    var showsComposer: Bool { (asking || session?.state.phase == "exercise") && session?.pendingText == nil && arrival?.holding != true }
    var reply: String {
        get { draft.replies[step] ?? "" }
        set { draft.replies[step] = newValue; scheduleSave() }
    }
    func restore() async {
        guard !loaded else { return }
        do {
            // Initialize storage for an archived entry on a fresh device while the account is active.
            // Later background writes still refuse to recreate a directory removed at sign-out.
            try service.checkSession()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let saved = try await persistence.read(); try service.checkSession(); draft = saved
        }
        catch { self.error = "Practice could not be opened. Your saved replies have not been changed." }
        loaded = true
    }
    func warmTopics() async {
        guard !Task.isCancelled, loaded, !attemptedWarmup, draft.sessionID == nil, session == nil, error == nil else { return }
        attemptedWarmup = true
        // The invitation stays closed until the learner explicitly opens practice.
        warmedID = try? await preparedSession().id
    }
    private func preparedSession() async throws -> PracticeSession {
        if let preparing { return try await preparing.value }
        let task = Task { try await service.preparePractice(entryID: entryID, analysisID: analysisID) }
        preparing = task
        defer { preparing = nil }
        return try await task.value
    }
    private var practiceID: String? { session?.id ?? draft.sessionID ?? warmedID }
    func openPractice() async {
        guard loaded, !sending else { return }
        if practiceID != nil {
            await refresh()
            await portraits()
        } else if error == nil {
            await prepare()
        }
    }
    func prepare() async {
        guard loaded, !sending else { return }
        await perform { try await self.preparedSession() }
        await portraits()
    }
    func refresh() async {
        guard let id = practiceID else { return }
        await perform { try await self.service.practice(id) }
    }
    var shouldWatch: Bool { !sending && error == nil && session?.busy == true }
    func watch() async {
        while shouldWatch && !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1.5)); try service.checkSession() }
            catch { return }
            guard shouldWatch, let id = session?.id else { return }
            do { await accept(try await service.practice(id)) }
            catch is CancellationError { return }
            catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
                return
            }
        }
    }
    func send(_ action: String) async {
        guard let session, !busy else { return }
        let text = ["answer", "message"].contains(action) ? reply : nil
        if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        let request = PracticeRequest(requestId: UUID().uuidString.lowercased(), expectedVersion: session.version,
            action: action, text: text, topicIds: action == "select" ? session.state.topics.map(\.id).filter(selected.contains) : nil)
        draft.pending = request
        arrival = animatesReplies ? PracticeArrival(request, after: session.state.turns, previous: arrival) : nil
        await submitPending()
    }
    func retry() async {
        guard !sending else { return }
        if draft.pending != nil {
            if session == nil { await refresh() }
            await submitPending()
        } else if let session, session.error != nil {
            await perform { try await self.service.retryPractice(session.id) }
        } else if practiceID != nil {
            await refresh()
        } else {
            await prepare()
        }
    }
    private func unsentAnswer(for input: PracticeRequest) -> String? {
        // A retried navigation may already be showing a different question.
        guard input.action == "next" || input.action == "finish",
              session?.version == input.expectedVersion, session?.state.phase == "exercise", !asking else { return nil }
        return draft.replies[step]
    }
    private func submitPending() async {
        guard let id = session?.id ?? draft.sessionID, let input = draft.pending, !sending else { return }
        let previousStep = step
        let unsent = unsentAnswer(for: input)
        await perform {
            guard await self.flush() else {
                try Task.checkCancellation()
                throw CocoaError(.fileWriteUnknown)
            }
            let result = try await self.service.practiceTurn(id, input: input)
            self.draft.pending = nil
            if let text = input.text, self.draft.replies[previousStep] == text { self.draft.replies[previousStep] = "" }
            self.clearAbandonedReplies(input, result: result, key: previousStep, unsent: unsent)
            self.asking = false
            return result
        }
    }
    private func clearAbandonedReplies(_ input: PracticeRequest, result: PracticeSession, key: String, unsent: String?) {
        guard result.error == nil, result.version >= (session?.version ?? 0) else { return }
        if input.action == "restart" {
            // Question identifiers can be reused in a new run of the same practice.
            draft.replies.removeAll()
        } else if let unsent, draft.replies[key] == unsent {
            draft.replies[key] = nil
        }
    }
    private func perform(_ work: () async throws -> PracticeSession) async {
        guard !sending else { return }
        sending = true; error = nil
        defer { sending = false }
        do { await accept(try await work()) }
        catch is CancellationError { arrival = nil }
        catch { await rejected(error) }
    }
    private func rejected(_ failure: Error) async {
        if case APIClientError.rejected(let status, _) = failure, [409, 422].contains(status) {
            draft.pending = nil
            guard await flush() else { return }
            if let id = session?.id, let current = try? await service.practice(id) { await accept(current) }
        }
        if error == nil { error = failure.localizedDescription }
    }
    private func accept(_ value: PracticeSession) async {
        if value.version >= (session?.version ?? 0) {
            history.record(from: session, to: value)
            introduction = animatesReplies
                ? introduction.receiving(from: session, to: value, continuing: !history.points.isEmpty)
                : .settled
            arrival = arrival?.receiving(value)
            if value.state.phase == "topics", session?.state.phase != "topics" {
                selected = Set(draft.pending?.topicIds ?? value.state.topicIds)
            }
            session = value
            draft.sessionID = value.id
        } else { arrival = nil }
        // A replay may return an older version; its acknowledged request must still be cleared on disk.
        await flush()
    }
    // A server response can win the race with the first render. Drive deadlines from
    // the local send and response, without relying on SwiftUI observing every phase.
    private func schedulePresentation() {
        presentation?.cancel()
        guard let step = arrival?.nextStep else { return }
        presentation = Task { [weak self] in
            do { try await Task.sleep(until: step.instant, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.arrival?.advance(step)
        }
    }
    private func scheduleSave() {
        saving?.cancel()
        saving = Task {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            await save()
        }
    }
    @discardableResult func flush() async -> Bool { saving?.cancel(); return await save() }
    @discardableResult private func save() async -> Bool {
        do { try service.checkSession(); try await persistence.write(draft); return true }
        // A new keystroke can cancel the previous save just as its debounce ends.
        catch is CancellationError { return false }
        catch { self.error = "Your reply could not be saved on this device. Keep this screen open and retry."; return false }
    }
    func portraits() async {
        guard tutorAvatar == nil || narratorAvatar == nil else { return }
        do {
            let preferences = try await service.tutorPreferences()
            tutorAvatar = preferences.tutors.first { $0.id == (preferences.selectedId ?? "hana") }?.avatarUrl
            let selection = try await service.audioState(entryID: entryID, analysisID: analysisID, revision: session?.replyRevision ?? 0)
            narratorAvatar = try await service.voices().first { $0.id == selection.voiceId }?.avatarUrl
        } catch { /* A failed portrait load is retried when practice is opened. */ }
    }
}
