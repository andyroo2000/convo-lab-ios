import Foundation

struct ClozeLocalProgress: nonisolated Codable, Sendable {
    struct LastReview: nonisolated Codable, Sendable {
        let at: Date
        let contextID: String?
    }
    let leaseID: String
    var cards: [String: StudyCard]
    var rotation: ClozePreparedSnapshot.Rotation
    var productionRun: ClozeProductionRun
    var exposures: [String: ClozePreparedSnapshot.Exposure]
    var lastReviews: [String: LastReview]
    var policy: ClozePolicyProgress? = nil
    var requiresRefresh: Bool? = nil
    var introductions: [String: Date] = [:]

    init(lease: ClozePreparedLease) throws {
        guard lease.snapshot.version == 1 else { throw ClozeProjectionError.unavailable }
        leaseID = lease.id
        cards = Dictionary(uniqueKeysWithValues: lease.snapshot.cards.map { ($0.id, $0.card) })
        rotation = lease.snapshot.rotation
        productionRun = try ClozeProductionRun.from(lease.snapshot.target.evidence)
        policy = try ClozePolicyProgress.from(lease.snapshot)
        exposures = Dictionary(uniqueKeysWithValues: lease.snapshot.exposures.map { ($0.cardId, $0) })
        lastReviews = [:]
        for prepared in lease.snapshot.cards {
            if let raw = prepared.schedule["last_reviewed_at"]?.stringValue,
               let at = ISO8601Milliseconds.date(from: raw) {
                let contextID = prepared.id == lease.snapshot.productionCardId ? rotation.lastContextId : nil
                lastReviews[prepared.id] = LastReview(at: at, contextID: contextID)
            }
        }
    }

    func sameDayRelearning(card: StudyCard, at date: Date, timeZone: String) -> Bool {
        guard ["learning", "relearning"].contains(card.state.queueState),
              let last = lastReviews[card.reviewCardID] else { return false }
        return ClozeStudyClock.day(last.at, timeZone: timeZone) == ClozeStudyClock.day(date, timeZone: timeZone)
    }

    func repeatingContext(card: StudyCard, at date: Date, timeZone: String) -> String? {
        guard sameDayRelearning(card: card, at: date, timeZone: timeZone),
              let last = lastReviews[card.reviewCardID], last.at < date else { return nil }
        return last.contextID
    }

    func separated(cardID: String, at date: Date) -> Bool {
        !exposures.values.contains { exposure in
            let until = exposure.cardId == cardID ? exposure.previewSeparationUntil : exposure.separationUntil
            return until.map { $0 > date } ?? false
        }
    }

    mutating func expose(_ event: ClozeOfflineEvent, at date: Date, target: ClozeTarget) {
        let hours: Int
        if case let .number(value) = target.policy["separationHours"] { hours = min(168, max(24, Int(exactly: value) ?? 24)) } else { hours = 24 }
        let until = ClozeStudyClock.separatedUntil(date, timeZone: event.timeZone, hours: hours)
        let previous = exposures[event.cardId]
        let preview = !event.kind.changesSchedule
        let previewUntil = preview ? max(previous?.previewSeparationUntil ?? .distantPast, until) : previous?.previewSeparationUntil
        exposures[event.cardId] = .init(cardId: event.cardId, exposedAt: max(previous?.exposedAt ?? .distantPast, date),
            separationUntil: max(previous?.separationUntil ?? .distantPast, until), previewSeparationUntil: previewUntil)
    }
}
