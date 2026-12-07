import Foundation

struct ClozeProductionRun: nonisolated Codable, Equatable, Sendable {
    var dayCount = 0
    var contextIds: [String] = []
    var firstReviewedAt: Date?
    var lastReviewedAt: Date?
    var lastStudyDay: String?

    var diverse: Bool { dayCount >= 2 && Set(contextIds).count >= 2 }

    var ready: Bool {
        guard dayCount >= 3, diverse, let firstReviewedAt, let lastReviewedAt else { return false }
        return lastReviewedAt.timeIntervalSince(firstReviewedAt) >= 7 * 86400
    }

    static func from(_ evidence: JSONValue) throws -> Self {
        guard let value = evidence["productionRun"] else { throw ClozeProjectionError.missingEvidence }
        return try StorageCodec.decoder.decode(Self.self, from: StorageCodec.encoder.encode(value))
    }

    mutating func accept(_ event: ClozeOfflineEvent, sameDayRelearning: Bool) {
        guard event.kind == .review, let rating = event.rating, let reviewedAt = event.reviewedAt else { return }
        // Backend lapses reset the run even during same-day relearning.
        if rating == "again" {
            self = Self()
            return
        }
        guard ["hard", "good", "easy"].contains(rating), !sameDayRelearning, let contextID = event.contextId else { return }
        let day = ClozeStudyClock.day(event.shownAt, timeZone: event.timeZone)
        guard day != lastStudyDay else { return }
        dayCount += 1
        if !contextIds.contains(contextID) { contextIds.append(contextID) }
        firstReviewedAt = firstReviewedAt ?? reviewedAt
        lastReviewedAt = reviewedAt
        lastStudyDay = day
    }
}

enum ClozeProjectionError: LocalizedError {
    case missingEvidence, unavailable, invalidEvent, pendingReviews

    var errorDescription: String? {
        switch self {
        case .pendingReviews: "Sync pending reviews before refreshing this word."
        case .missingEvidence: "Connect to refresh this word’s study history."
        case .unavailable: "This card is not ready for an offline review."
        case .invalidEvent: "This review could not be recorded. Keep it open and try again."
        }
    }
}
