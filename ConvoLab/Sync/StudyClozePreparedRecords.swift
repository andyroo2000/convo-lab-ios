import Foundation
import SwiftData

@MainActor
enum StudyClozePreparedRecords {
    static func fetch(context: ModelContext, userID: Int, identifiers: Set<String>) throws -> [LocalCardRecord] {
        let values = Array(identifiers)
        var records: [PersistentIdentifier: LocalCardRecord] = [:]
        for start in stride(from: 0, to: values.count, by: 200) {
            let batch = Array(values[start..<min(start + 200, values.count)])
            let found = try context.fetch(descriptor(userID: userID, batch: batch))
            records.merge(found.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        }
        return Array(records.values)
    }

    private static func descriptor(userID: Int, batch: [String]) -> FetchDescriptor<LocalCardRecord> {
        FetchDescriptor<LocalCardRecord>(predicate: #Predicate {
            $0.userID == userID && (batch.contains($0.normalizedID) || batch.contains($0.syncID))
        })
    }
}
