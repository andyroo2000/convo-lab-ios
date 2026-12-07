import CryptoKit
import Foundation

enum ClozeRotation {
    static func next(snapshot: inout ClozePreparedSnapshot, repeating contextID: String? = nil) -> ClozePreparedSnapshot.Context? {
        if let contextID, let context = snapshot.contexts.first(where: { $0.id == contextID }) { return context }
        let valid = Set(snapshot.contexts.map(\.id))
        var remaining = (snapshot.rotation.remainingContextIds ?? []).filter { valid.contains($0) }
        if remaining.isEmpty {
            snapshot.rotation.cycle += 1
            remaining = ordered(targetID: snapshot.target.id, cycle: snapshot.rotation.cycle,
                                ids: Array(valid), lastID: snapshot.rotation.lastContextId)
        }
        guard let next = remaining.first else { return nil }
        snapshot.rotation.remainingContextIds = Array(remaining.dropFirst())
        snapshot.rotation.lastContextId = next
        return snapshot.contexts.first { $0.id == next }
    }

    static func ordered(targetID: String, cycle: Int, ids: [String], lastID: String?) -> [String] {
        var result = ids.sorted { digest("\(targetID):\(cycle):\($0)") < digest("\(targetID):\(cycle):\($1)") }
        if result.count > 1, result[0] == lastID { result.swapAt(0, 1) }
        return result
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
