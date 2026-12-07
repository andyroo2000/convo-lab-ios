import Foundation

struct ClozeFrozenPrompt: nonisolated Codable, Sendable {
    let targetID: String
    let leaseID: String
    let card: StudyCard
    var event: ClozeOfflineEvent
}

struct ClozeLocalSnapshot: nonisolated Codable, Sendable {
    var leases: [String: ClozePreparedLease] = [:]
    var preparing: [String: String] = [:]
    var prompts: [String: ClozeFrozenPrompt] = [:]
    var pending: [ClozePendingUpload] = []
    var outcomes: [String: ClozeOfflineOutcome] = [:]
}

/// One atomic document commits the frozen display and its exposure together.
/// A damaged document is an error, never an empty replacement for pending work.
struct ClozeLocalStorage {
    let userID: Int
    var root = URL.applicationSupportDirectory.appending(path: "RotatingCloze", directoryHint: .isDirectory)
    var directory: URL { root.appending(path: String(userID), directoryHint: .isDirectory) }
    var file: URL { directory.appending(path: "session.json") }

    func load() throws -> ClozeLocalSnapshot {
        guard FileManager.default.fileExists(atPath: file.path) else { return ClozeLocalSnapshot() }
        return try StorageCodec.decoder.decode(ClozeLocalSnapshot.self, from: Data(contentsOf: file))
    }

    func save(_ snapshot: ClozeLocalSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try StorageCodec.encoder.encode(snapshot)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func remove() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
