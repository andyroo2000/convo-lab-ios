import Foundation

struct ClozePlaybackEvent: nonisolated Codable, Equatable, Sendable {
    enum Surface: String, Codable, Sendable { case prompt, answer }
    let id: String
    let surface: Surface
    let playedAt: Date

    enum CodingKeys: String, CodingKey { case id, surface, playedAt }

    nonisolated func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(surface, forKey: .surface)
        try fields.encode(ISO8601Milliseconds.string(from: playedAt), forKey: .playedAt)
    }
}

struct ClozePendingPlayback: nonisolated Codable, Identifiable, Sendable {
    var id: String { event.id }
    let targetID: String
    let leaseID: String
    let attemptID: String
    let event: ClozePlaybackEvent
    var rejection: String?

    func matches(_ other: Self) -> Bool {
        targetID == other.targetID && leaseID == other.leaseID && attemptID == other.attemptID && event == other.event
    }
}

struct ClozePlaybackResponse: nonisolated Decodable, Sendable {
    struct Outcome: nonisolated Decodable, Sendable {
        let activityId: String
        let attemptId: String
        let status: String
        let invalidatedReviewIds: [String]

        var canonicalOutcome: ClozeOfflineOutcome {
            .init(attemptId: attemptId, status: status, reason: nil, invalidatedReviewIds: invalidatedReviewIds)
        }
    }
    let outcome: Outcome
}
