import Foundation

extension ClozeOfflineOutbox {
    /// Persist before starting the player. Downloading or prewarming audio never calls this method.
    @discardableResult
    func recordPlayback(targetID: String, surface: ClozePlaybackEvent.Surface, at date: Date = .now) throws -> ClozePlaybackEvent {
        let date = ISO8601Milliseconds.canonicalDate(date)
        guard let prompt = state.prompts[targetID], var progress = state.progress[prompt.leaseID] else {
            throw ClozeProjectionError.unavailable
        }
        let prepared = try lease(prompt.leaseID)
        let start = surface == .answer ? prompt.event.revealedAt : prompt.event.shownAt
        let media = surface == .answer ? prompt.card.presentation.back.audioURL : prompt.card.presentation.front.audioURL
        guard let start, date >= start, date <= prepared.expiresAt, media != nil else { throw ClozeProjectionError.unavailable }
        let event = ClozePlaybackEvent(id: ClientIdentifier.ulid().lowercased(), surface: surface, playedAt: date)
        progress.expose(prompt.event, at: date, target: prepared.snapshot.target)
        try update {
            $0.progress[prompt.leaseID] = progress
            $0.playbacks.append(.init(targetID: targetID, leaseID: prompt.leaseID, attemptID: prompt.event.attemptId, event: event))
        }
        return event
    }
}
