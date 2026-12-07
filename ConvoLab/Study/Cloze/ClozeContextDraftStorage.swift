import CryptoKit
import Foundation

struct ClozeContextLocalDraft: nonisolated Codable, Equatable, Sendable {
    var context: ClozeEditableContext
    var content: ClozeContextContent
    var generation: ClozeGenerationInput?
    var pendingChange: ClozeContextChange?

}

struct ClozeContextDraftStorage {
    let userID: Int
    let targetID: String
    var root = URL.applicationSupportDirectory.appending(path: "ClozeContextDrafts")

    var file: URL {
        let key = SHA256.hash(data: Data(targetID.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appending(path: String(userID)).appending(path: key + ".json")
    }

    func load() throws -> [ClozeContextLocalDraft] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let drafts = try JSONDecoder().decode([ClozeContextLocalDraft].self, from: Data(contentsOf: file))
        guard drafts.allSatisfy({ $0.context.targetId == targetID }),
              Set(drafts.map { $0.context.id }).count == drafts.count else { throw APIClientError.invalidResponse }
        return drafts
    }

    func save(_ draft: ClozeContextLocalDraft) throws {
        guard draft.context.targetId == targetID else { throw APIClientError.invalidResponse }
        var drafts = try load()
        if let index = drafts.firstIndex(where: { $0.context.id == draft.context.id }) { drafts[index] = draft }
        else { drafts.append(draft) }
        try write(drafts)
    }

    func remove(contextID: String) throws {
        try write(load().filter { $0.context.id != contextID })
    }

    /// Called only by explicit recovery. Never discard an unreadable user document.
    func preserveForRecovery() throws -> URL? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let destination = file.deletingPathExtension().appendingPathExtension("recovery-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    private func write(_ drafts: [ClozeContextLocalDraft]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(drafts).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
