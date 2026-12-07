import Foundation

enum ClozePendingActivity {
    case playback(ClozePendingPlayback)
    case report(ClozePendingReport)
    case undo(ClozePendingUndo)

    static func next(in state: ClozeLocalSnapshot) -> Self? {
        let parents = Set(state.pending.map { $0.event.attemptId })
        if let playback = state.playbacks.first(where: { $0.rejection == nil && !parents.contains($0.attemptID) }) {
            return .playback(playback)
        }
        if let report = state.reports.first(where: { $0.rejection == nil && !parents.contains($0.attemptID) }) { return .report(report) }
        return state.undos.first(where: { $0.rejection == nil && !parents.contains($0.attemptID) }).map(Self.undo)
    }

    func send(api: APIClient, token: String?) async throws -> ClozeOfflineOutcome {
        switch self {
        case let .undo(pending): return try await pending.send(api: api, token: token)
        case let .playback(pending):
            let response: ClozePlaybackResponse = try await api.request(
                "/api/study/cloze-pilot/\(pending.targetID)/attempts/\(pending.attemptID)/audio/\(pending.id)",
                method: "POST", body: pending.event, authorizationToken: token)
            guard response.outcome.activityId == pending.id, response.outcome.attemptId == pending.attemptID,
                  response.outcome.status == "recorded" else { throw APIClientError.invalidResponse }
            return response.outcome.canonicalOutcome
        case let .report(pending):
            let response: ClozeReportResponse = try await api.request(
                "/api/study/cloze-pilot/\(pending.targetID)/attempts/\(pending.attemptID)/reports/\(pending.id)",
                method: "POST", body: pending.event, authorizationToken: token)
            guard response.outcome.activityId == pending.id, response.outcome.attemptId == pending.attemptID,
                  response.outcome.contextId == pending.contextID, response.outcome.status == "reported" else { throw APIClientError.invalidResponse }
            return response.outcome.canonicalOutcome
        }
    }

    func acknowledge(in state: inout ClozeLocalSnapshot, outcome: ClozeOfflineOutcome) {
        switch self {
        case let .undo(pending):
            state.progress[pending.leaseID]?.requiresRefresh = true
            state.undos.removeAll { $0.id == pending.id }
        case let .playback(pending):
            if !outcome.invalidatedReviewIds.isEmpty { state.progress[pending.leaseID]?.requiresRefresh = true }
            state.playbacks.removeAll { $0.id == pending.id }
        case let .report(pending):
            state.progress[pending.leaseID]?.requiresRefresh = true
            state.reports.removeAll { $0.id == pending.id }
        }
    }

    func reject(in state: inout ClozeLocalSnapshot, message: String) {
        switch self {
        case let .undo(pending):
            guard let index = state.undos.firstIndex(where: { $0.id == pending.id }) else { return }
            state.undos[index].rejection = message
            state.progress[pending.leaseID]?.requiresRefresh = true
        case let .playback(pending):
            guard let index = state.playbacks.firstIndex(where: { $0.id == pending.id }) else { return }
            state.playbacks[index].rejection = message
            state.progress[pending.leaseID]?.requiresRefresh = true
        case let .report(pending):
            guard let index = state.reports.firstIndex(where: { $0.id == pending.id }) else { return }
            state.reports[index].rejection = message
            state.progress[pending.leaseID]?.requiresRefresh = true
        }
    }
}
