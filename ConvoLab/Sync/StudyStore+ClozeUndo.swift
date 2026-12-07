import Foundation

extension StudyStore {
    /// Returns false when the durable request is waiting for connectivity. Canonical sync
    /// removes the grade/count only after acknowledgement; exposure receipts are retained.
    func undoClozeReview(eventID: String, cardBefore: StudyCard) async throws -> Bool {
        try requirePersistentWrites()
        guard let userID = activeUserID else { throw CancellationError() }
        let activation = accountActivationGeneration
        try clozeStudy.outbox.queueUndo(attemptID: eventID, card: cardBefore)
        guard try await flushClozeUndo(userID: userID, activation: activation) else { return false }
        if let pending = clozeStudy.outbox.state.undos.first(where: { $0.attemptID == eventID }) {
            if let rejection = pending.rejection { throw ClozeUndoError(message: rejection) }
            return false
        }
        return true
    }
    private func flushClozeUndo(userID: Int, activation: Int) async throws -> Bool {
        do { try await flushClozeReviews() }
        catch is CancellationError { throw CancellationError() }
        catch {
            guard isCurrentActivation(userID, generation: activation) else { throw CancellationError() }
            return false
        }
        guard isCurrentActivation(userID, generation: activation) else { throw CancellationError() }
        return true
    }

}

struct ClozeUndoError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
