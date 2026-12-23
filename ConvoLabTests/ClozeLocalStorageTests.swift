import XCTest
@testable import ConvoLab

final class ClozeLocalStorageTests: XCTestCase {
    @MainActor
    func testRelaunchReleasesPracticeEditsWithoutDroppingTheirExposure() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeLocalStorage(userID: 41, root: root)
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "attempt", cardId: "card", contextId: "context",
                                     contextRevision: 2, kind: .practice, shownAt: .now, timeZone: "UTC")
        var state = ClozeLocalSnapshot()
        state.prompts["target"] = ClozeFrozenPrompt(targetID: "target", leaseID: "lease", card: card(), event: event)
        state.pending = [ClozePendingUpload(targetID: "target", leaseID: "lease", event: event)]
        state.edits = [ClozeReviewEdit(targetID: "target", attemptID: event.attemptId,
                                       change: .context(id: "context", version: 3, content: .init()))]
        try storage.save(state)
        let restored = try storage.load()
        XCTAssertTrue(restored.prompts.isEmpty)
        XCTAssertEqual(restored.pending.first?.event.id, "receipt")
        XCTAssertEqual(restored.edits, state.edits)
    }

    @MainActor
    func testFrozenPromptAndPendingExposureSurviveRelaunchWithoutCrossingAccounts() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeLocalStorage(userID: 41, root: root)
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "attempt", cardId: "card", contextId: "context",
                                     contextRevision: 2, kind: .review, shownAt: Date(timeIntervalSince1970: 1000),
                                     timeZone: "America/New_York")
        var state = ClozeLocalSnapshot()
        state.prompts["target"] = ClozeFrozenPrompt(targetID: "target", leaseID: "lease", card: card(), event: event)
        state.pending = [ClozePendingUpload(targetID: "target", leaseID: "lease", event: event)]
        try storage.save(state)
        let restored = try ClozeLocalStorage(userID: 41, root: root).load()
        XCTAssertEqual(restored.prompts["target"]?.event.attemptId, "attempt")
        XCTAssertEqual(restored.prompts["target"]?.card.prompt["clozeText"]?.stringValue, "雨で{{c1::延期した}}。")
        XCTAssertEqual(restored.pending.first?.event.id, "receipt")
        XCTAssertTrue(try ClozeLocalStorage(userID: 42, root: root).load().pending.isEmpty)
    }

    @MainActor
    func testDamagedDocumentCannotSilentlyErasePendingWork() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ClozeLocalStorage(userID: 43, root: root)
        try storage.save(ClozeLocalSnapshot())
        let damaged = Data("incomplete document".utf8)
        try damaged.write(to: storage.file)
        XCTAssertThrowsError(try storage.load())
        XCTAssertEqual(try Data(contentsOf: storage.file), damaged)
    }

    @MainActor
    func testPhasePayloadUsesStableIdentityAndExplicitMillisecondTimes() throws {
        let event = ClozeOfflineEvent(id: "receipt", attemptId: "attempt", cardId: "card", contextId: nil,
                                     contextRevision: nil, kind: .audio, shownAt: Date(timeIntervalSince1970: 1000.123),
                                     timeZone: "Asia/Tokyo")
        let data = try StorageCodec.encoder.encode(event)
        let decoded = try StorageCodec.decoder.decode(ClozeOfflineEvent.self, from: data)
        XCTAssertEqual(decoded.id, event.id)
        XCTAssertEqual(decoded.shownAt.timeIntervalSince1970, 1000.123, accuracy: 0.001)
        XCTAssertNil(decoded.rating)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["kind"] as? String, "audio")
        XCTAssertEqual(object["timeZone"] as? String, "Asia/Tokyo")
    }

    @MainActor
    private func card() -> StudyCard {
        StudyCard(id: "card", noteId: nil, cardType: "cloze",
                  prompt: .object(["clozeText": .string("雨で{{c1::延期した}}。")]), answer: .object([:]),
                  state: .init(dueAt: nil, introducedAt: nil, failedAt: nil, queueState: "review", scheduler: nil, source: .null),
                  answerAudioSource: nil, createdAt: .distantPast, updatedAt: .distantPast)
    }
}
