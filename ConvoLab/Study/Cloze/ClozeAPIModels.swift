import Foundation

struct ClozeTarget: nonisolated Codable, Identifiable, Sendable {
    struct CardAvailability: nonisolated Codable, Identifiable, Sendable {
        let id: String
        let kind: String
        let dueAt: Date?
        let role: String
        let policyReason: String?
        let availableAt: Date?
    }
    let id: String
    let label: String
    let sense: String
    let timeZone: String
    let policy: JSONValue
    let policyVersion: Int
    let evidence: JSONValue
    let cards: [CardAvailability]
}

struct ClozePreparedLease: nonisolated Codable, Identifiable, Sendable {
    let id: String
    let issuedAt: Date
    let expiresAt: Date
    var snapshot: ClozePreparedSnapshot
}

struct ClozePreparedSnapshot: nonisolated Codable, Sendable {
    struct PolicyProjection: nonisolated Codable, Sendable {
        let version: Int
        let productionActive: Bool
        let activatedAt: Date?
    }
    struct PreparedCard: nonisolated Codable, Sendable {
        let id: String
        var card: StudyCard
        let schedule: JSONValue
        let contentRevision: Int
        var availableWithoutPolicyAt: Date? = nil
    }
    struct Context: nonisolated Codable, Identifiable, Sendable {
        struct Bundle: nonisolated Codable, Sendable {
            let prompt: JSONValue
            let answer: JSONValue
        }
        let id: String
        let revision: Int
        let evidenceVersion: Int
        let bundle: Bundle
    }
    struct Rotation: nonisolated Codable, Sendable {
        var cycle: Int
        var remainingContextIds: [String]?
        var lastContextId: String?
    }
    struct Exposure: nonisolated Codable, Sendable {
        let cardId: String
        let exposedAt: Date
        let separationUntil: Date?
        let previewSeparationUntil: Date?
    }
    let version: Int
    let target: ClozeTarget
    let productionCardId: String
    var rotation: Rotation
    var cards: [PreparedCard]
    let contexts: [Context]
    let exposures: [Exposure]
    var policyProjection: PolicyProjection? = nil
}

struct ClozeOfflineEvent: nonisolated Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, nonisolated Codable, Sendable {
        case review, lesson, practice, preview, audio
        var changesSchedule: Bool { self == .review || self == .lesson }
    }
    let id: String
    let attemptId: String
    let cardId: String
    let contextId: String?
    let contextRevision: Int?
    let kind: Kind
    let shownAt: Date
    var revealedAt: Date?
    var reviewedAt: Date?
    var rating: String?
    let timeZone: String

    enum CodingKeys: String, CodingKey {
        case id, attemptId, cardId, contextId, contextRevision, kind, shownAt, revealedAt, reviewedAt, rating, timeZone
    }

    nonisolated func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(attemptId, forKey: .attemptId)
        try fields.encode(cardId, forKey: .cardId)
        try fields.encodeIfPresent(contextId, forKey: .contextId)
        try fields.encodeIfPresent(contextRevision, forKey: .contextRevision)
        try fields.encode(kind, forKey: .kind)
        // APIClient's generic encoder uses whole seconds. Event identity requires milliseconds.
        try fields.encode(ISO8601Milliseconds.string(from: shownAt), forKey: .shownAt)
        try fields.encodeIfPresent(revealedAt.map(ISO8601Milliseconds.string), forKey: .revealedAt)
        try fields.encodeIfPresent(reviewedAt.map(ISO8601Milliseconds.string), forKey: .reviewedAt)
        try fields.encodeIfPresent(rating, forKey: .rating)
        try fields.encode(timeZone, forKey: .timeZone)
    }

}

struct ClozePendingUpload: nonisolated Codable, Identifiable, Sendable {
    var id: String { event.id }
    let targetID: String
    let leaseID: String
    let event: ClozeOfflineEvent
    var rejection: String?
}

struct ClozeOfflineOutcome: nonisolated Codable, Sendable {
    let attemptId: String
    let status: String
    let reason: String?
    let invalidatedReviewIds: [String]
}

struct ClozeTargetsResponse: nonisolated Decodable, Sendable { let targets: [ClozeTarget] }
struct ClozeLeaseResponse: nonisolated Decodable, Sendable { let lease: ClozePreparedLease }
struct ClozeOutcomeResponse: nonisolated Decodable, Sendable { let outcome: ClozeOfflineOutcome }
