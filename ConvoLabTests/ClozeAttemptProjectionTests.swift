import XCTest
@testable import ConvoLab

final class ClozeAttemptProjectionTests: XCTestCase {
    @MainActor
    func testFrozenPromptRevealsAndGradesAtomicallyAcrossRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let api = APIClient(baseURL: URL(string: "https://example.test")!)
        let first = ClozeOfflineOutbox(api: api, root: root)
        try first.activate(userID: 1)
        let lease = try fixture()
        try first.cache(lease)
        let at = lease.issuedAt.addingTimeInterval(1.123456)
        let prompt = try first.begin(targetID: "target", cardID: "card", at: at)
        XCTAssertEqual(prompt.event.shownAt, ISO8601Milliseconds.canonicalDate(at))
        XCTAssertThrowsError(try first.begin(targetID: "target", cardID: "card", practice: true, at: at))
        XCTAssertEqual(prompt.event.id, prompt.event.id.lowercased())
        XCTAssertEqual(prompt.event.attemptId, prompt.event.attemptId.lowercased())
        XCTAssertThrowsError(try first.reveal(targetID: "target", at: at.addingTimeInterval(-1)))
        XCTAssertEqual(first.state.pending.count, 1)
        XCTAssertEqual(prompt.card.prompt["clozeText"]?.stringValue, "雨で{{c1::延期した}}。")
        XCTAssertEqual(first.state.progress["lease"]?.rotation.remainingContextIds, ["a", "b"])
        let restored = ClozeOfflineOutbox(api: api, root: root)
        try restored.activate(userID: 1)
        XCTAssertEqual(try restored.begin(targetID: "target", cardID: "card", at: at).event, prompt.event)
        let reveal = try restored.reveal(targetID: "target", at: at.addingTimeInterval(1))
        XCTAssertEqual(try restored.reveal(targetID: "target", at: at.addingTimeInterval(2)).event, reveal.event)
        XCTAssertThrowsError(try restored.grade(targetID: "target", rating: .good, at: at))
        XCTAssertEqual(restored.state.pending.count, 2)
        let result = try restored.grade(targetID: "target", rating: .again, at: at.addingTimeInterval(3))
        XCTAssertFalse(result.practice)
        XCTAssertEqual(restored.state.pending.count, 3)
        XCTAssertEqual(Set(restored.state.pending.map { $0.event.attemptId }), [prompt.event.attemptId])
        XCTAssertEqual(restored.state.progress["lease"]?.rotation.remainingContextIds, ["b"])
        XCTAssertNil(restored.state.prompts["target"])
        XCTAssertThrowsError(try restored.grade(targetID: "target", rating: .good, at: at.addingTimeInterval(4)))
        let due = try XCTUnwrap(result.after.state.dueAt)
        let retry = try restored.begin(targetID: "target", cardID: "card", at: due)
        XCTAssertEqual(retry.event.contextId, "a")
        XCTAssertEqual(retry.sameDayRelearning, true)
    }

    @MainActor
    func testPracticeBlocksSiblingsAndDoesNotAdvanceRotationOrSchedule() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: APIClient(baseURL: URL(string: "https://example.test")!), root: root)
        try box.activate(userID: 1)
        let lease = try fixture()
        try box.cache(lease)
        let at = lease.issuedAt.addingTimeInterval(1)
        _ = try box.begin(targetID: "target", cardID: "card", practice: true, at: at)
        _ = try box.reveal(targetID: "target", at: at)
        let result = try box.grade(targetID: "target", rating: .easy, at: at)
        XCTAssertTrue(result.practice)
        XCTAssertEqual(result.before.state, result.after.state)
        XCTAssertEqual(box.state.progress["lease"]?.rotation.remainingContextIds, ["a", "b"])
        XCTAssertThrowsError(try box.begin(targetID: "target", cardID: "card", at: at.addingTimeInterval(60)))
        XCTAssertFalse(try XCTUnwrap(box.state.progress["lease"]).separated(cardID: "sibling", at: at.addingTimeInterval(60)))
    }

    @MainActor
    func testSeparationRequiresElapsedHoursAcrossDaylightSavingAndMidnight() throws {
        let at = try XCTUnwrap(ISO8601Milliseconds.date(from: "2026-03-07T23:30:00-05:00"))
        let until = ClozeStudyClock.separatedUntil(at, timeZone: "America/New_York", hours: 24)
        XCTAssertEqual(until.timeIntervalSince(at), 86400)
        XCTAssertEqual(ClozeStudyClock.day(until, timeZone: "America/New_York"), "2026-03-09")
    }

    @MainActor
    func testNewCardNeedsReservationAndExpiredOrStaleProgressCannotStartReview() throws {
        let lease = try fixture(new: true)
        var progress = try ClozeLocalProgress(lease: lease)
        let at = lease.issuedAt.addingTimeInterval(1)
        XCTAssertThrowsError(try ClozePromptProjection.select(lease: lease, progress: progress, cardID: "card", at: at, practice: false))
        progress.introductions["card"] = at
        XCTAssertEqual(try ClozePromptProjection.select(lease: lease, progress: progress, cardID: "card", at: at, practice: false).context?.id, "a")
        XCTAssertThrowsError(try ClozePromptProjection.select(lease: lease, progress: progress, cardID: "card", at: lease.expiresAt.addingTimeInterval(1), practice: false))
        progress.requiresRefresh = true
        XCTAssertThrowsError(try ClozePromptProjection.select(lease: lease, progress: progress, cardID: "card", at: at, practice: false))
    }

    @MainActor
    func testBundleRefreshCannotBypassAnUnuploadedGrade() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: APIClient(baseURL: URL(string: "https://example.test")!), root: root)
        try box.activate(userID: 1)
        let lease = try fixture()
        try box.cache(lease)
        let at = lease.issuedAt.addingTimeInterval(1)
        _ = try box.begin(targetID: "target", cardID: "card", at: at)
        _ = try box.reveal(targetID: "target", at: at)
        _ = try box.grade(targetID: "target", rating: .good, at: at)
        let refreshed = ClozePreparedLease(id: "new-lease", issuedAt: lease.issuedAt, expiresAt: lease.expiresAt, snapshot: lease.snapshot)
        XCTAssertThrowsError(try box.cache(refreshed))
        XCTAssertEqual(box.state.leaseIDs["target"], "lease")
        XCTAssertEqual(box.state.progress["lease"]?.rotation.remainingContextIds, ["b"])
        XCTAssertEqual(box.state.pending.count, 3)
    }

    @MainActor
    func testExpiredPromptsCanBeAbandonedBeforeOrAfterRevealWithoutLosingUploads() async throws {
        for revealed in [false, true] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let box = ClozeOfflineOutbox(api: APIClient(baseURL: URL(string: "https://example.test")!), root: root)
            try box.activate(userID: 1)
            let lease = try fixture()
            try box.cache(lease)
            let at = lease.expiresAt.addingTimeInterval(-1)
            let prompt = try box.begin(targetID: "target", cardID: "card", at: at)
            if revealed {
                _ = try box.reveal(targetID: "target", at: at)
                XCTAssertThrowsError(try box.grade(targetID: "target", rating: .good, at: lease.expiresAt.addingTimeInterval(1)))
            } else {
                XCTAssertThrowsError(try box.reveal(targetID: "target", at: lease.expiresAt.addingTimeInterval(1)))
            }
            try box.abandon(targetID: "target")
            XCTAssertEqual(box.state.pending.count, revealed ? 2 : 1)
            XCTAssertNil(box.state.prompts["target"])
            XCTAssertEqual(box.state.pending.first?.event, prompt.event)
            XCTAssertEqual(box.state.progress["lease"]?.rotation.remainingContextIds, ["a", "b"])
            XCTAssertEqual(box.state.progress[lease.id]?.cards["card"]?.state, prompt.card.state)
        }
    }

    @MainActor
    func testWireEncodingPreservesMillisecondsEvenWithGenericAPIEncoder() throws {
        let at = Date(timeIntervalSince1970: 1000.123)
        let event = ClozeOfflineEvent(id: "id", attemptId: "attempt", cardId: "card", contextId: nil,
            contextRevision: nil, kind: .review, shownAt: at, revealedAt: at, reviewedAt: at, rating: "good", timeZone: "UTC")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(event)
        let decoded = try StorageCodec.decoder.decode(ClozeOfflineEvent.self, from: encoded)
        XCTAssertEqual(decoded.shownAt.timeIntervalSince1970, 1000.123, accuracy: 0.0001)
        XCTAssertEqual(decoded.revealedAt, decoded.shownAt)
        XCTAssertEqual(decoded.reviewedAt, decoded.shownAt)
    }

    @MainActor
    func testInterveningPreviewDemotesLocallyWithoutChangingFrozenWireIdentity() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let box = ClozeOfflineOutbox(api: APIClient(baseURL: URL(string: "https://example.test")!), root: root)
        try box.activate(userID: 1)
        let lease = try fixture()
        try box.cache(lease)
        let at = lease.issuedAt.addingTimeInterval(1)
        let prompt = try box.begin(targetID: "target", cardID: "card", at: at)
        let preview = ClozeOfflineEvent(id: "preview-receipt", attemptId: "preview-attempt", cardId: "card", contextId: "a",
            contextRevision: 1, kind: .preview, shownAt: at.addingTimeInterval(1), timeZone: "America/New_York")
        try box.update {
            $0.progress[lease.id]?.expose(preview, at: preview.shownAt, target: lease.snapshot.target)
            $0.pending.append(.init(targetID: "target", leaseID: lease.id, event: preview))
        }
        _ = try box.reveal(targetID: "target", at: at.addingTimeInterval(2))
        let result = try box.grade(targetID: "target", rating: .easy, at: at.addingTimeInterval(3))
        XCTAssertTrue(result.practice)
        XCTAssertEqual(result.after.state, prompt.card.state)
        XCTAssertEqual(result.event.kind, .review)
        XCTAssertEqual(result.event.attemptId, prompt.event.attemptId)
        XCTAssertEqual(box.state.progress[lease.id]?.rotation.remainingContextIds, ["a", "b"])
        XCTAssertEqual(box.state.pending.map { $0.event.kind }, [.review, .preview, .review, .review])
    }

    @MainActor
    private func fixture(new: Bool = false) throws -> ClozePreparedLease {
        let at = Date(timeIntervalSince1970: 1796644800)
        let card = StudyCard(id: "card", noteId: nil, cardType: "cloze", prompt: .object([:]), answer: .object([:]),
            state: .init(dueAt: at, introducedAt: new ? nil : at.addingTimeInterval(-86400), failedAt: nil,
                         queueState: new ? "new" : "review", scheduler: nil, source: .null), answerAudioSource: nil,
            clozeTargetId: "target", createdAt: at, updatedAt: at)
        let evidence = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(ClozeProductionRun()))
        let target = ClozeTarget(id: "target", label: "延期する", sense: "postpone", timeZone: "America/New_York",
            policy: .object(["separationHours": .number(24)]), policyVersion: 1,
            evidence: .object(["productionRun": evidence]),
            cards: [.init(id: "card", kind: "production", dueAt: at, role: "production", policyReason: nil, availableAt: at)])
        let contexts = ["a", "b"].map {
            ClozePreparedSnapshot.Context(id: $0, revision: 1, evidenceVersion: 1,
                bundle: .init(prompt: .object(["clozeText": .string("雨で{{c1::延期した}}。")]), answer: .object(["expression": .string("雨で延期した。")])) )
        }
        return .init(id: "lease", issuedAt: at, expiresAt: at.addingTimeInterval(5 * 86400),
            snapshot: .init(version: 1, target: target, productionCardId: "card",
                rotation: .init(cycle: 1, remainingContextIds: ["a", "b"], lastContextId: nil),
                cards: [.init(id: "card", card: card, schedule: .object([:]), contentRevision: 1)], contexts: contexts, exposures: []))
    }
}
