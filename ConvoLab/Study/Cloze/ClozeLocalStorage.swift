import Foundation

struct ClozeFrozenPrompt: nonisolated Codable, Sendable {
    let targetID: String
    let leaseID: String
    let card: StudyCard
    var event: ClozeOfflineEvent
    var rotationAfterGrade: ClozePreparedSnapshot.Rotation? = nil
    var sameDayRelearning: Bool? = nil
    var previousFamilyExposedAt: Date? = nil
    var isLessonRetry: Bool? = nil
}

/// One atomic document commits the frozen display and its exposure together.
/// A damaged document is an error, never an empty replacement for pending work.
struct ClozeLocalStorage {
    let userID: Int
    var root = URL.applicationSupportDirectory.appending(path: "RotatingCloze", directoryHint: .isDirectory)
    var directory: URL { root.appending(path: String(userID), directoryHint: .isDirectory) }
    var file: URL { directory.appending(path: "session.json") }
    var bundles: ClozeBundleCache { ClozeBundleCache(directory: directory.appending(path: "bundles")) }

    func load() throws -> ClozeLocalSnapshot {
        guard FileManager.default.fileExists(atPath: file.path) else { return ClozeLocalSnapshot() }
        var snapshot = try StorageCodec.decoder.decode(ClozeLocalSnapshot.self, from: Data(contentsOf: file))
        // Lesson retries and Toughest Practice are session-only. Keep their receipts and saved edits.
        snapshot.prompts = snapshot.prompts.filter { $0.value.event.kind != .practice && $0.value.isLessonRetry != true }
        if !snapshot.legacyLeases.isEmpty {
            for (targetID, lease) in snapshot.legacyLeases {
                try bundles.store(lease)
                snapshot.leaseIDs[targetID] = lease.id
            }
            snapshot.legacyLeases = [:]
            try save(snapshot)
        }
        return snapshot
    }

    func save(_ snapshot: ClozeLocalSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try StorageCodec.encoder.encode(snapshot)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Explicit recovery preserves the entire damaged account, including queued receipts and bundles.
    func preserveForRecovery() throws -> URL? {
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        let destination = root.appending(path: "recovery-\(userID)-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: directory, to: destination)
        return destination
    }

    func remove() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
