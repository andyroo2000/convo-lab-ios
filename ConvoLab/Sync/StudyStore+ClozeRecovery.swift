import Foundation

extension StudyStore {
    /// Fetch canonical schedules before archiving the file outbox, so abandoned optimistic
    /// grades cannot survive in SQLite after the durable overlay has been recovered.
    func recoverClozeReviews() async throws {
        try requirePersistentWrites()
        guard let userID = activeUserID else { throw CancellationError() }
        let generation = accountActivationGeneration
        let fingerprint = try clozeRecoveryFingerprint()
        let originals = clozeStudy.outbox.state.progress.values.flatMap { $0.cards.values }
            + libraryCards.filter(\.requiresClozeAttempt)
        let cardsByID = Dictionary(originals.map { ($0.reviewCardID, $0) }, uniquingKeysWith: { _, latest in latest })
        let canonical = try await canonicalClozeRecoveryCards(Array(cardsByID.keys), userID: userID, generation: generation)
        // MainActor stays synchronous from this guard through the archive; new work cannot interleave.
        guard try clozeRecoveryFingerprint() == fingerprint else { throw ClozeProjectionError.pendingReviews }
        // Do not discard missing-card cases; their backup needs an explicit repair decision.
        guard Set(canonical.map(\.reviewCardID)) == Set(cardsByID.keys) else { throw ClozeProjectionError.unavailable }
        for card in canonical {
            let local = cardsByID[card.reviewCardID] ?? card
            try upsertLocalCard(local.preservingSchedule(from: card), markedDirty: false)
        }
        try context.save()
        // If archiving fails, the outbox remains authoritative and its overlay is retained.
        // Saving canonical schedules first also makes retry safe after a crash between the two stores.
        _ = try clozeStudy.recover()
        localCardRepository.clearDecodedCache()
        invalidatedClozeReviewIDs.formUnion(clozeSessionGrades.keys)
        clozeSessionGrades = [:]
        sessionCompletedCardIDs = sessionCompletedCardIDs.subtracting(Set(originals.map(\.id)))
        if !lessonSessionIsPresented { loadLocalCards(userID: userID) }
        loadLibraryCards(userID: userID)
        await refreshOverview()
    }

    private func clozeRecoveryFingerprint() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(clozeStudy.outbox.state)
    }

    private func canonicalClozeRecoveryCards(_ ids: [String], userID: Int, generation: Int) async throws -> [StudyCard] {
        var canonical: [StudyCard] = []
        for offset in stride(from: 0, to: ids.count, by: 50) {
            let batch = Array(ids[offset..<min(offset + 50, ids.count)])
            let response: StudyCardBatchResponse = try await api.request("/api/study/cards/batch", method: "POST", body: StudyCardBatchRequest(ids: batch))
            guard isCurrentActivation(userID, generation: generation) else { throw CancellationError() }
            canonical.append(contentsOf: response.cards)
        }
        return canonical
    }
}
