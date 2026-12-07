import CryptoKit
import Foundation

/// Immutable bundles are written once, outside the frequently committed outbox document.
struct ClozeBundleCache {
    let directory: URL

    func file(_ leaseID: String) -> URL {
        let key = SHA256.hash(data: Data(leaseID.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: key + ".json")
    }

    func load(_ leaseID: String) throws -> ClozePreparedLease {
        let lease = try StorageCodec.decoder.decode(ClozePreparedLease.self, from: Data(contentsOf: file(leaseID)))
        guard lease.id == leaseID else { throw CacheError.identityMismatch }
        return lease
    }

    func store(_ lease: ClozePreparedLease) throws {
        let data = try canonicalData(lease)
        let destination = file(lease.id)
        if FileManager.default.fileExists(atPath: destination.path) {
            guard try Data(contentsOf: destination) == data else { throw CacheError.immutableBundleChanged }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func prune(keeping leaseIDs: Set<String>) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let retained = Set(leaseIDs.map { file($0).lastPathComponent })
        for item in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if item.pathExtension == "json", !retained.contains(item.lastPathComponent) {
                try FileManager.default.removeItem(at: item)
            }
        }
    }

    private func canonicalData(_ lease: ClozePreparedLease) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(lease))
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    enum CacheError: Error { case identityMismatch, immutableBundleChanged }
}
