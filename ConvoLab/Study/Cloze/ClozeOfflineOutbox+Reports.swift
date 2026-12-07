import Foundation

extension ClozeOfflineOutbox {
    /// Persist the report before dismissing the example. Parent phases upload first.
    @discardableResult
    func report(targetID: String, at date: Date = .now) throws -> ClozeReportEvent {
        let date = ISO8601Milliseconds.canonicalDate(date)
        guard let prompt = state.prompts[targetID], let contextID = prompt.event.contextId,
              var progress = state.progress[prompt.leaseID] else { throw ClozeProjectionError.unavailable }
        let prepared = try lease(prompt.leaseID)
        guard date >= prompt.event.shownAt, date <= prepared.expiresAt else { throw ClozeProjectionError.unavailable }
        let event = ClozeReportEvent(id: ClientIdentifier.ulid().lowercased(), reportedAt: date)
        progress.expose(prompt.event, at: date, target: prepared.snapshot.target)
        // Other words remain usable offline; this family needs the canonical suppression/policy update.
        progress.requiresRefresh = true
        try update {
            $0.progress[prompt.leaseID] = progress
            $0.reports.append(.init(targetID: targetID, leaseID: prompt.leaseID,
                attemptID: prompt.event.attemptId, contextID: contextID, event: event))
            $0.prompts.removeValue(forKey: targetID)
        }
        return event
    }
}
