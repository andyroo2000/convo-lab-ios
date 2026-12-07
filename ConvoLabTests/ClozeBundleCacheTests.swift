import XCTest
@testable import ConvoLab

final class ClozeBundleCacheTests: XCTestCase {
    @MainActor
    func testBundlesAreImmutableAndHotStateContainsOnlyReferences() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeLocalStorage(userID: 1, root: root)
        let lease = fixture()
        try storage.bundles.store(lease)
        let original = try Data(contentsOf: storage.bundles.file(lease.id))
        try storage.bundles.store(lease)
        var changed = lease
        changed.snapshot.rotation.cycle = 9
        XCTAssertThrowsError(try storage.bundles.store(changed))
        var state = ClozeLocalSnapshot()
        state.leaseIDs["target"] = lease.id
        try storage.save(state)
        XCTAssertEqual(try Data(contentsOf: storage.bundles.file(lease.id)), original)
        XCTAssertEqual(try storage.bundles.load(lease.id).snapshot.rotation.cycle, 1)
        XCTAssertLessThan(try Data(contentsOf: storage.file).count, original.count)
        try storage.bundles.prune(keeping: [lease.id])
        XCTAssertNoThrow(try storage.bundles.load(lease.id))
        try storage.bundles.prune(keeping: [])
        XCTAssertThrowsError(try storage.bundles.load(lease.id))
    }

    @MainActor
    func testRecoveryPreservesDamagedReceiptsAndAccountRemovalIsIsolated() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let damaged = ClozeLocalStorage(userID: 1, root: root)
        let other = ClozeLocalStorage(userID: 2, root: root)
        try damaged.save(ClozeLocalSnapshot())
        try other.save(ClozeLocalSnapshot())
        let bytes = Data("damaged pending work".utf8)
        try bytes.write(to: damaged.file)
        let preserved = try XCTUnwrap(damaged.preserveForRecovery())
        XCTAssertEqual(try Data(contentsOf: preserved.appending(path: "session.json")), bytes)
        XCTAssertTrue(try damaged.load().pending.isEmpty)
        try damaged.remove()
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preserved.path))
    }

    @MainActor
    func testRetentionProtectsPendingAndFrozenAttempts() {
        var state = ClozeLocalSnapshot()
        for number in 0..<200 {
            let id = String(format: "%04d", number)
            state.outcomes[id] = .init(attemptId: id, status: "graded", reason: nil, invalidatedReviewIds: [])
            state.outcomeRecordedAt[id] = Date(timeIntervalSince1970: Double(200 - number))
        }
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "0199", cardId: "card", contextId: nil,
                                     contextRevision: nil, kind: .audio, shownAt: .now, timeZone: "UTC")
        state.pending = [.init(targetID: "target", leaseID: "old-lease", event: event)]
        state.leaseIDs["target"] = "new-lease"
        ClozeLocalRetention.trimOutcomes(&state)
        XCTAssertEqual(state.outcomes.count, 101)
        XCTAssertNotNil(state.outcomes["0000"])
        XCTAssertNotNil(state.outcomes["0001"])
        XCTAssertNotNil(state.outcomes["0199"])
        XCTAssertNil(state.outcomes["0198"])
        XCTAssertEqual(ClozeLocalRetention.referencedLeases(state), ["old-lease", "new-lease"])
    }

    @MainActor
    func testFailedSaveDoesNotPublishUnsavedState() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let api = APIClient(baseURL: URL(string: "https://example.test")!)
        let outbox = ClozeOfflineOutbox(api: api, root: root)
        try outbox.activate(userID: 1)
        try outbox.update { $0.preparing["target"] = "stable" }
        let storage = ClozeLocalStorage(userID: 1, root: root)
        let saved = try Data(contentsOf: storage.file)
        try FileManager.default.removeItem(at: storage.directory)
        try Data("blocks directory creation".utf8).write(to: storage.directory)
        XCTAssertThrowsError(try outbox.update { $0.preparing["target"] = "unsaved" })
        XCTAssertEqual(outbox.state.preparing["target"], "stable")
        try FileManager.default.removeItem(at: storage.directory)
        try FileManager.default.createDirectory(at: storage.directory, withIntermediateDirectories: true)
        try saved.write(to: storage.file)
        XCTAssertEqual(try storage.load().preparing["target"], "stable")
    }

    @MainActor
    func testOutboxRefreshRetainsPendingLeaseAndRecoveryKeepsOriginalData() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = ClozeOfflineOutbox(api: APIClient(baseURL: URL(string: "https://example.test")!), root: root)
        try outbox.activate(userID: 1)
        try outbox.cache(fixture(id: "old"))
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "attempt", cardId: "card", contextId: nil,
                                     contextRevision: nil, kind: .audio, shownAt: .now, timeZone: "UTC")
        try outbox.update { $0.pending = [.init(targetID: "target", leaseID: "old", event: event)] }
        XCTAssertThrowsError(try outbox.cache(fixture(id: "new")))
        XCTAssertEqual(try outbox.lease("old").id, "old")
        XCTAssertEqual(outbox.state.leaseIDs["target"], "old")
        let preserved = try XCTUnwrap(outbox.recoverAccount(userID: 1))
        XCTAssertTrue(outbox.state.pending.isEmpty)
        let prior = try StorageCodec.decoder.decode(ClozeLocalSnapshot.self, from: Data(contentsOf: preserved.appending(path: "session.json")))
        XCTAssertEqual(prior.pending.first?.id, "receipt")
    }

    @MainActor
    func testLegacyEmbeddedBundleMigratesAndDamagedCacheCanBeRepaired() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeLocalStorage(userID: 1, root: root)
        var legacy = ClozeLocalSnapshot()
        legacy.legacyLeases["target"] = fixture()
        try storage.save(legacy)
        var original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: storage.file)) as? [String: Any])
        original.removeValue(forKey: "leaseIDs")
        original.removeValue(forKey: "outcomeRecordedAt")
        try JSONSerialization.data(withJSONObject: original).write(to: storage.file)
        let migrated = try storage.load()
        XCTAssertEqual(migrated.leaseIDs["target"], "lease")
        XCTAssertTrue(migrated.legacyLeases.isEmpty)
        let damaged = Data("truncated bundle".utf8)
        try damaged.write(to: storage.bundles.file("lease"))
        try storage.bundles.store(fixture())
        XCTAssertEqual(try storage.bundles.load("lease").id, "lease")
        let backups = try FileManager.default.contentsOfDirectory(at: storage.bundles.directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(".damaged-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), damaged)
    }

    @MainActor
    func testUnreadableBundleIsNotDisplaced() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = ClozeBundleCache(directory: root)
        // Reading a directory as Data fails before decoding, just like a protected/unreadable file.
        try FileManager.default.createDirectory(at: cache.file("lease"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try cache.store(fixture()))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(names, [cache.file("lease").lastPathComponent])
    }

    @MainActor
    func testRecoveringAnotherAccountDoesNotSwitchTheActiveAccount() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let outbox = ClozeOfflineOutbox(api: APIClient(baseURL: URL(string: "https://example.test")!), root: root)
        try outbox.activate(userID: 1)
        try outbox.update { $0.preparing["target"] = "stable" }
        try ClozeLocalStorage(userID: 2, root: root).save(ClozeLocalSnapshot())
        XCTAssertNotNil(try outbox.recoverAccount(userID: 2))
        XCTAssertEqual(outbox.activeUserID, 1)
        XCTAssertEqual(outbox.state.preparing["target"], "stable")
    }

    @MainActor
    func testMigrationPreservesPendingReceiptWhoseOldBundleIsMissing() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeLocalStorage(userID: 1, root: root)
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "attempt", cardId: "card", contextId: nil,
                                     contextRevision: nil, kind: .audio, shownAt: Date(timeIntervalSince1970: 1000), timeZone: "UTC")
        var legacy = ClozeLocalSnapshot()
        legacy.legacyLeases["target"] = fixture(id: "latest")
        legacy.pending = [.init(targetID: "target", leaseID: "missing-old", event: event)]
        try storage.save(legacy)
        let migrated = try storage.load()
        XCTAssertEqual(migrated.pending.first?.leaseID, "missing-old")
        XCTAssertEqual(migrated.pending.first?.event, event)
        XCTAssertThrowsError(try storage.bundles.load("missing-old"))
        XCTAssertEqual(try storage.bundles.load("latest").id, "latest")
    }

    @MainActor
    private func fixture(id: String = "lease") -> ClozePreparedLease {
        let target = ClozeTarget(id: "target", label: "延期", sense: "postpone", timeZone: "UTC",
                                 policy: .null, policyVersion: 1, evidence: .null, cards: [])
        let snapshot = ClozePreparedSnapshot(version: 1, target: target, productionCardId: "card",
                                             rotation: .init(cycle: 1, remainingContextIds: [], lastContextId: nil),
                                             cards: [], contexts: [], exposures: [])
        return .init(id: id, issuedAt: .distantPast, expiresAt: .distantFuture, snapshot: snapshot)
    }
}
