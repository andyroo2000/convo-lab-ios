import Foundation

extension ClozeOfflineOutbox {
    /// Authoring exposes a word without selecting or advancing a review context.
    @discardableResult
    func recordAuthoringExposure(targetID: String, audio: Bool = false, at date: Date = .now) throws -> ClozeOfflineEvent {
        let date = ISO8601Milliseconds.canonicalDate(date)
        guard let id = state.leaseIDs[targetID] else { throw ClozeProjectionError.unavailable }
        let prepared = try lease(id)
        guard date >= prepared.issuedAt, date <= prepared.expiresAt else { throw ClozeProjectionError.unavailable }
        var progress = try state.progress[id] ?? ClozeLocalProgress(lease: prepared)
        let event = ClozeOfflineEvent(id: ClientIdentifier.ulid().lowercased(), attemptId: ClientIdentifier.ulid().lowercased(),
            cardId: prepared.snapshot.productionCardId, contextId: nil, contextRevision: nil,
            kind: audio ? .audio : .preview, shownAt: date, timeZone: prepared.snapshot.target.timeZone)
        progress.expose(event, at: date, target: prepared.snapshot.target)
        try update {
            $0.progress[id] = progress
            $0.pending.append(.init(targetID: targetID, leaseID: id, event: event))
        }
        return event
    }
}
