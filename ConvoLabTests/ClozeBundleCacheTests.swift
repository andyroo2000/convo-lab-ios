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
        }
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "0000", cardId: "card", contextId: nil,
                                     contextRevision: nil, kind: .audio, shownAt: .now, timeZone: "UTC")
        state.pending = [.init(targetID: "target", leaseID: "old-lease", event: event)]
        state.leaseIDs["target"] = "new-lease"
        ClozeLocalRetention.trimOutcomes(&state)
        XCTAssertEqual(state.outcomes.count, 101)
        XCTAssertNotNil(state.outcomes["0000"])
        XCTAssertNil(state.outcomes["0001"])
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
    private func fixture() -> ClozePreparedLease {
        let target = ClozeTarget(id: "target", label: "延期", sense: "postpone", timeZone: "UTC",
                                 policy: .null, policyVersion: 1, evidence: .null, cards: [])
        let snapshot = ClozePreparedSnapshot(version: 1, target: target, productionCardId: "card",
                                             rotation: .init(cycle: 1, remainingContextIds: [], lastContextId: nil),
                                             cards: [], contexts: [], exposures: [])
        return .init(id: "lease", issuedAt: .distantPast, expiresAt: .distantFuture, snapshot: snapshot)
    }
}
