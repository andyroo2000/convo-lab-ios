import Foundation

@MainActor
@Observable
final class JournalTutorSettingsModel {
    enum Change: Equatable {
        case tutor(String)
        case feedback(JournalFeedbackLevel)

        var isTutor: Bool {
            if case .tutor = self { return true }
            return false
        }

        func matches(_ preferences: JournalTutorPreferences) -> Bool {
            switch self {
            case .tutor(let id): preferences.selectedId == id
            case .feedback(let level): preferences.feedbackLevel == level
            }
        }
    }

    private let service: JournalService
    private var saved: JournalTutorPreferences?
    private var pending: [Change] = []
    private(set) var saving: Task<Void, Never>?
    private(set) var errorMessage: String?
    private(set) var tutorRevision = 0

    init(service: JournalService) { self.service = service }

    var preferences: JournalTutorPreferences? {
        guard var result = saved else { return nil }
        for change in pending {
            switch change {
            case .tutor(let id): result.selectedId = id
            case .feedback(let level): result.feedbackLevel = level
            }
        }
        return result
    }

    func load() async {
        errorMessage = nil
        do { saved = try await service.tutorPreferences() }
        catch { errorMessage = "Your tutor preferences could not be loaded." }
    }

    func select(_ change: Change) {
        guard let preferences, !change.matches(preferences) else { return }
        errorMessage = nil
        // The first request may already be on the wire. Keep only the newest
        // subsequent choice for each field, even when tapping back to the original.
        if let index = pending.dropFirst().firstIndex(where: { $0.isTutor == change.isTutor }) {
            pending.remove(at: index)
        }
        pending.append(change)
        if saving == nil { saving = Task { await savePendingChanges() } }
    }

    private func savePendingChanges() async {
        defer { saving = nil }
        while let change = pending.first {
            do {
                let response = try await save(change)
                guard change.matches(response) else { throw APIClientError.invalidResponse }
                saved = response
                if change.isTutor { tutorRevision += 1 }
            } catch {
                if !pending.dropFirst().contains(where: { $0.isTutor == change.isTutor }) {
                    errorMessage = "Couldn’t save your \(change.isTutor ? "tutor" : "feedback level"). Tap a choice to try again."
                }
            }
            pending.removeFirst()
        }
    }

    private func save(_ change: Change) async throws -> JournalTutorPreferences {
        switch change {
        case .tutor(let id): try await service.chooseTutor(id)
        case .feedback(let level): try await service.chooseFeedbackLevel(level)
        }
    }
}
