import Foundation

struct ClozeLearningPolicy: nonisolated Codable, Equatable, Sendable {
    enum Path: String, nonisolated Codable, CaseIterable, Sendable {
        case productionFirst = "production_first", recognitionFirst = "recognition_first", keepBoth = "keep_both"
        var label: String {
            switch self { case .productionFirst: "Production first"; case .recognitionFirst: "Recognition first"; case .keepBoth: "Keep both" }
        }
    }
    enum Unlock: String, nonisolated Codable, CaseIterable, Sendable {
        case successfulRetrieval = "successful_retrieval", guru, master
        var label: String {
            switch self { case .successfulRetrieval: "First successful retrieval"; case .guru: "Guru"; case .master: "Master" }
        }
    }
    var path: Path = .productionFirst
    var unlockAfter: Unlock = .successfulRetrieval
    var replaceMeaning = true
    var replaceAudio = false
    var keepListening = false
    var keepMeaning = false
    var separationHours = 24
    var enabled = true
    var roles: [String: String] = [:]
    var keepCardIds: [String] = []

    static func decode(_ value: JSONValue) throws -> Self {
        let data = try StorageCodec.encoder.encode(value)
        guard let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var defaults = try JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(Self())) as? [String: Any] else {
            throw APIClientError.invalidResponse
        }
        defaults.merge(fields) { _, server in server }
        return try StorageCodec.decoder.decode(Self.self, from: JSONSerialization.data(withJSONObject: defaults))
    }

    mutating func keep(_ id: String, enabled: Bool) {
        var ids = Set(keepCardIds)
        if enabled { ids.insert(id) } else { ids.remove(id) }
        keepCardIds = ids.sorted()
    }
}

struct ClozePolicyChange: Encodable {
    let expectedVersion: Int
    let settings: ClozeLearningPolicy
}
struct ClozePolicyResponse: nonisolated Decodable { let target: ClozeTarget }
