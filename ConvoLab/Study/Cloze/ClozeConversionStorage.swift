import Foundation

struct ClozeConversionStorage {
    let ownerID: Int
    var root = URL.applicationSupportDirectory.appending(path: "ClozeConversions")
    var file: URL { root.appending(path: "\(ownerID).json") }

    func load() throws -> [ClozePendingConversion] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let records = try JSONDecoder().decode([ClozePendingConversion].self, from: Data(contentsOf: file))
        guard Set(records.map(\.id)).count == records.count else { throw APIClientError.invalidResponse }
        return records
    }

    func save(_ pending: ClozePendingConversion) throws {
        var records = try load()
        if let index = records.firstIndex(where: { $0.id == pending.id }) {
            let saved = records[index]
            guard saved.definition == pending.definition, saved.sourceCards == pending.sourceCards else { throw APIClientError.invalidResponse }
            if let receipt = saved.receipt, receipt != pending.receipt { throw APIClientError.invalidResponse }
            records[index] = pending
        } else { records.append(pending) }
        try write(records)
    }

    func remove(_ id: String, applied: Bool = false) throws {
        let records = try load()
        if let saved = records.first(where: { $0.id == id }), saved.receipt != nil, !saved.rejected, !applied {
            throw ClozeConversionError(message: "Retry the submitted conversion before changing its choices.")
        }
        try write(records.filter { $0.id != id })
    }

    func preserveForRecovery() throws -> URL? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let backup = root.appending(path: "\(ownerID)-recovery-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: file, to: backup)
        return backup
    }

    private func write(_ records: [ClozePendingConversion]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
