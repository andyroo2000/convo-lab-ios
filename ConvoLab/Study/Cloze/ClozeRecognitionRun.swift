import Foundation

struct ClozeRecognitionRun: nonisolated Codable, Sendable {
    var dayCount = 0
    var contextIds: [String] = []
    var firstReviewedAt: Date?
    var lastReviewedAt: Date?
    var lastStudyDay: String?
    var hasSuccess = false
    var hasListeningGap = false

    mutating func accept(_ event: ClozeOfflineEvent, sameDayRelearning: Bool, previousExposure: Date?) {
        guard event.kind == .review, let rating = event.rating, let reviewed = event.reviewedAt else { return }
        if rating == "again" {
            let success = hasSuccess
            self = Self()
            hasSuccess = success
            return
        }
        guard ["hard", "good", "easy"].contains(rating) else { return }
        hasSuccess = true
        let day = ClozeStudyClock.day(reviewed, timeZone: event.timeZone)
        guard !sameDayRelearning, day != lastStudyDay else { return }
        dayCount += 1
        firstReviewedAt = firstReviewedAt ?? reviewed
        lastReviewedAt = reviewed
        lastStudyDay = day
        if let previousExposure, reviewed.timeIntervalSince(previousExposure) >= 7 * 86400 { hasListeningGap = true }
    }

    func listeningReady(activatedAt: Date?) -> Bool {
        guard dayCount >= 3, hasListeningGap, let lastReviewedAt, let activatedAt else { return false }
        return lastReviewedAt > activatedAt
    }
}
