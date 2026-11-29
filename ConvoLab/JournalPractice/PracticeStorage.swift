import Foundation
import CryptoKit

nonisolated struct PracticeDraft: Codable, Sendable {
    var sessionID: String?
    var pending: PracticeRequest?
    var replies: [String: String] = [:]
}

nonisolated struct PracticeStorage: Sendable {
    let file: URL
    let ownerDirectory: URL

    init(directory: URL, entryID: String, analysisID: String) {
        ownerDirectory = directory
        file = directory.appending(path: "answers/\(entryID.lowercased())/practice-\(analysisID.lowercased()).json")
    }

    func read() throws -> PracticeDraft {
        guard FileManager.default.fileExists(atPath: file.path) else { return PracticeDraft() }
        return try JSONDecoder().decode(PracticeDraft.self, from: Data(contentsOf: file))
    }

    func write(_ draft: PracticeDraft, preserveUnreadable: Bool = true) throws {
        guard FileManager.default.fileExists(atPath: ownerDirectory.path) else { throw CocoaError(.fileNoSuchFile) }
        if preserveUnreadable, FileManager.default.fileExists(atPath: file.path), (try? read()) == nil {
            let data = try Data(contentsOf: file)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            try data.write(to: file.appendingPathExtension("recovery-" + digest), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(draft).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
