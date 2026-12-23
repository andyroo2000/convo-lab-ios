import Foundation

extension StudyStore {
    func retryClozeWork() async throws {
        try requirePersistentWrites()
        guard let userID = activeUserID else { throw CancellationError() }
        let generation = accountActivationGeneration
        let outbox = clozeStudy.outbox
        try outbox.update { snapshot in
            for index in snapshot.pending.indices { snapshot.pending[index].rejection = nil }
            for index in snapshot.playbacks.indices { snapshot.playbacks[index].rejection = nil }
            for index in snapshot.reports.indices { snapshot.reports[index].rejection = nil }
            for index in snapshot.undos.indices { snapshot.undos[index].rejection = nil }
            for index in snapshot.edits.indices { snapshot.edits[index].rejection = nil }
        }
        try await flushClozeReviews()
        guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
    }
}
