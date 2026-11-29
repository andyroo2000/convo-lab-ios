import Foundation
import Observation

@MainActor @Observable
final class PracticeModel {
    nonisolated deinit {}
    let service: JournalService
    let entryID: String
    let analysisID: String
    private let storage: PracticeStorage
    var session: PracticeSession?
    var draft = PracticeDraft()
    var selected = Set<String>()
    var error: String?
    var sending = false
    var tutorAvatar: String?
    var narratorAvatar: String?
    var asking = false

    init(entry: JournalEntryModel, analysis: JournalAnalysis) {
        service = entry.store.service; entryID = entry.id; analysisID = analysis.id
        storage = PracticeStorage(directory: entry.store.storage.directory, entryID: entry.id, analysisID: analysis.id)
        do { draft = try storage.read() }
        catch { self.error = "Your saved practice reply could not be read. Keep this screen open." }
    }

    var busy: Bool { sending || session?.busy == true || draft.pending != nil }
    var step: String {
        let question = session?.state.turns.last { $0.kind == "question" }?.id ?? "teaching"
        return "\(session?.state.topicIndex ?? 0):\(question):\(asking)"
    }
    var showsComposer: Bool { (asking || session?.state.phase == "exercise") && session?.pendingText == nil }
    var reply: String {
        get { draft.replies[step] ?? "" }
        set { draft.replies[step] = newValue; save() }
    }

    func prepare() async {
        guard !sending else { return }
        await perform { try await self.service.preparePractice(entryID: self.entryID, analysisID: self.analysisID) }
        await portraits()
    }

    func refresh() async {
        guard let id = session?.id ?? draft.sessionID else { return }
        await perform { try await self.service.practice(id) }
    }

    func watch() async {
        while session?.busy == true && !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(1.5)); try service.checkSession() }
            catch { return }
            guard let id = session?.id else { return }
            do { accept(try await service.practice(id)) }
            catch is CancellationError { return }
            catch { self.error = error.localizedDescription; return }
        }
    }

    func send(_ action: String) async {
        guard let session, !busy else { return }
        let text = ["answer", "message"].contains(action) ? reply : nil
        if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        let input = PracticeRequest(requestId: UUID().uuidString.lowercased(), expectedVersion: session.version,
                                    action: action, text: text, topicIds: action == "select" ? session.state.topics.map(\.id).filter(selected.contains) : nil)
        draft.pending = input
        guard save() else { draft.pending = nil; return }
        await submitPending()
    }

    func retry() async {
        if draft.pending != nil { await submitPending(); return }
        guard let id = session?.id else { await prepare(); return }
        await perform { try await self.service.retryPractice(id) }
    }

    private func submitPending() async {
        guard let id = session?.id ?? draft.sessionID, let input = draft.pending, !sending else { return }
        let previousStep = step
        await perform {
            let result = try await self.service.practiceTurn(id, input: input)
            self.draft.pending = nil
            if input.text != nil { self.draft.replies[previousStep] = "" }
            self.asking = false
            return result
        }
    }

    private func perform(_ work: () async throws -> PracticeSession) async {
        sending = true; error = nil
        defer { sending = false }
        do { accept(try await work()) }
        catch is CancellationError { }
        catch {
            if case APIClientError.rejected(let status, _) = error, [409, 422].contains(status) { draft.pending = nil; save() }
            self.error = error.localizedDescription
        }
    }

    private func accept(_ value: PracticeSession) {
        guard value.version >= (session?.version ?? 0) else { return }
        session = value; draft.sessionID = value.id; save()
    }

    @discardableResult private func save() -> Bool {
        do { try service.checkSession(); try storage.write(draft); return true }
        catch { self.error = "Your reply could not be saved on this device. Keep this screen open and retry."; return false }
    }

    func portraits() async {
        do {
            let preferences = try await service.tutorPreferences()
            tutorAvatar = preferences.tutors.first { $0.id == (preferences.selectedId ?? "hana") }?.avatarUrl
            let revision = session?.replyRevision ?? 0
            let selection = try await service.audioState(entryID: entryID, analysisID: analysisID, revision: revision)
            narratorAvatar = try await service.voices().first { $0.id == selection.voiceId }?.avatarUrl
        } catch { /* Portraits are display-only; generation and saved replies remain usable. */ }
    }
}
