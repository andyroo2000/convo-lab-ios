import Foundation

struct ClozeReportEvent: nonisolated Codable, Equatable, Sendable {
    let id: String
    let reportedAt: Date
    enum CodingKeys: String, CodingKey { case id, reportedAt }

    nonisolated func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(ISO8601Milliseconds.string(from: reportedAt), forKey: .reportedAt)
    }
}

struct ClozePendingReport: nonisolated Codable, Identifiable, Sendable {
    var id: String { event.id }
    let targetID: String
    let leaseID: String
    let attemptID: String
    let contextID: String
    let event: ClozeReportEvent
    var rejection: String?

    func matches(_ other: Self) -> Bool {
        targetID == other.targetID && leaseID == other.leaseID && attemptID == other.attemptID
            && contextID == other.contextID && event == other.event
    }
}

struct ClozeReportResponse: nonisolated Decodable, Sendable {
    struct Outcome: nonisolated Decodable, Sendable {
        let activityId: String
        let attemptId: String
        let contextId: String
        let status: String
        let suppressed: Bool
        let invalidatedReviewIds: [String]

        var canonicalOutcome: ClozeOfflineOutcome {
            .init(attemptId: attemptId, status: status, reason: nil, invalidatedReviewIds: invalidatedReviewIds)
        }
    }
    let outcome: Outcome
}
