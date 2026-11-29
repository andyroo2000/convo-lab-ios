import Foundation

extension JournalService {
    func preparePractice(entryID: String, analysisID: String) async throws -> PracticeSession {
        let value: JournalResource<PracticeSession> = try await request(path(entryID) + "/practice", method: "POST", body: PracticePrepare(analysisId: analysisID))
        return value.data
    }

    func practice(_ id: String) async throws -> PracticeSession {
        let value: JournalResource<PracticeSession> = try await request(practicePath(id))
        return value.data
    }

    func practiceTurn(_ id: String, input: PracticeRequest) async throws -> PracticeSession {
        let value: JournalResource<PracticeSession> = try await request(practicePath(id) + "/turn", method: "POST", body: input)
        return value.data
    }

    func retryPractice(_ id: String) async throws -> PracticeSession {
        let value: JournalResource<PracticeSession> = try await request(practicePath(id) + "/retry", method: "POST")
        return value.data
    }

    private func practicePath(_ id: String) throws -> String {
        guard ClientIdentifier.isULID(id) else { throw APIClientError.invalidResponse }
        return "/api/journal/practice/" + id.lowercased()
    }
}

nonisolated private struct PracticePrepare: Encodable, Sendable { let analysisId: String }
