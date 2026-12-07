import Foundation

struct ClozeEditableContext: nonisolated Codable, Equatable, Identifiable, Sendable {
    let id: String
    let targetId: String
    var revision: Int
    var editorVersion: Int
    var draft: ClozeContextContent?
    var published: ClozeContextContent?
    var disabledAt: String?
    var removedAt: String?
}

struct ClozeContextWorkspace: nonisolated Codable, Sendable {
    struct Target: nonisolated Codable, Sendable {
        let id: String
        let label: String
        let sense: String
    }
    let target: Target
    let contexts: [ClozeEditableContext]
}

struct ClozeContextChange: nonisolated Codable, Equatable, Sendable {
    enum Action: String, nonisolated Codable, Sendable {
        case save, publish, disable, remove, enable, preview, copy
    }
    let action: Action
    let expectedVersion: Int
    var content: ClozeContextContent?
    var sourceCardId: String?
    var sourceRevision: Int?
    var sameSenseConfirmed: Bool?
    var audioMatchesConfirmed: Bool?
    var previewId: String?
    var retireSource: Bool?
    var retireSameSenseConfirmed: Bool?
    var expectedPolicyVersion: Int?
}

struct ClozeContextResponse: nonisolated Decodable, Sendable {
    let context: ClozeEditableContext
}

struct ClozeContextGeneration: nonisolated Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, nonisolated Codable, Sendable { case speech, reading }
    let id: String
    let contextId: String
    let expectedVersion: Int
    let kind: Kind
    let status: String
    let error: String?
    nonisolated var isPending: Bool { ["queued", "processing"].contains(status) }
}

struct ClozeGenerationInput: nonisolated Codable, Equatable, Sendable {
    let id: String
    let expectedVersion: Int
    let kind: ClozeContextGeneration.Kind
}

struct ClozeGenerationResponse: nonisolated Decodable, Sendable {
    let generation: ClozeContextGeneration
    let context: ClozeEditableContext?
}
