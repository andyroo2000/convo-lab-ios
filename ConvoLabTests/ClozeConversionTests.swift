import XCTest
@testable import ConvoLab

final class ClozeConversionTests: XCTestCase {
    override func tearDown() { MockURLProtocol.handler = nil; super.tearDown() }

    @MainActor
    func testCanonicalSourceRevisionZeroUnicodeOffsetsAndProtectedRecognition() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        let definition = try fixture.choices().definition()
        let context = try XCTUnwrap(definition.contexts.first)
        XCTAssertEqual(context.sourceCardId, "source")
        XCTAssertEqual(context.sourceRevision, 0)
        XCTAssertEqual(context.content.sentence, "😀雨で延期した。")
        XCTAssertEqual(context.content.blankStart, 3)
        XCTAssertEqual(context.content.blankLength, 4)
        XCTAssertEqual(definition.productionCardId, "source")
        XCTAssertEqual(definition.roles["recognition"], .comprehension)
        XCTAssertTrue(definition.retireProductionCardIds.isEmpty)
    }

    @MainActor
    func testInvalidSourcesAndMissingAnchorFailBeforeAnyRequest() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        XCTAssertThrowsError(try ClozeConversionSource.context(fixture.card(revision: nil)))
        XCTAssertThrowsError(try ClozeConversionSource.context(fixture.card(text: "{{c1::雨}}で{{c2::延期}}。")))
        var choices = fixture.choices()
        choices.anchorID = "recognition"
        XCTAssertThrowsError(try choices.definition())
        choices = fixture.choices()
        choices.cards.append(choices.cards[0])
        XCTAssertThrowsError(try choices.definition())
    }

    @MainActor
    func testStoragePreservesImmutableReceiptsAndSeparatesAccounts() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        var pending = try await fixture.preview()
        let storage = fixture.session.storage
        pending.receipt = .init(previewId: "receipt", previewedAt: "2026-12-01T00:00:00.000Z")
        try storage.save(pending)
        XCTAssertThrowsError(try storage.remove(pending.id))
        var changed = pending
        changed.receipt = .init(previewId: "other", previewedAt: "2026-12-01T00:00:00.000Z")
        XCTAssertThrowsError(try storage.save(changed))
        var other = ClozeConversionStorage(ownerID: 2)
        other.root = storage.root
        XCTAssertTrue(try other.load().isEmpty)
        XCTAssertEqual(try storage.load().first, pending)
        pending.rejected = true
        try storage.save(pending)
        try storage.remove(pending.id)
        XCTAssertTrue(try storage.load().isEmpty)
    }

    @MainActor
    func testLostApplyResponseKeepsExactReceiptAcrossReloadAndCannotReset() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        _ = try await fixture.preview()
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await fixture.session.apply()
        let saved = try XCTUnwrap(fixture.session.storage.load().first)
        XCTAssertNotNil(saved.receipt)
        XCTAssertNil(fixture.session.plan)
        await fixture.session.reset()
        XCTAssertEqual(fixture.session.pending, saved)
        let reloaded = try ClozeConversionSession(store: fixture.review.store, root: fixture.session.storage.root)
        await reloaded.load()
        await reloaded.retry()
        XCTAssertEqual(try reloaded.storage.load().first, saved)
    }

    @MainActor
    func testDefiniteRejectionAllowsNewChoicesOnlyAfterCheckingUnappliedPlan() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        let pending = try await fixture.preview()
        let previewData = try fixture.planData(pending)
        MockURLProtocol.handler = { request in
            if request.httpMethod == "POST" {
                return ClozeConversionFixture.response(request, status: 409, data: Data("{\"message\":\"Source changed\"}".utf8))
            }
            return ClozeConversionFixture.response(request, data: previewData)
        }
        await fixture.session.apply()
        XCTAssertEqual(fixture.session.pending?.rejected, true)
        await fixture.session.reset()
        XCTAssertNil(fixture.session.pending)
        XCTAssertTrue(try fixture.session.storage.load().isEmpty)
    }

    @MainActor
    func testAppliedConversionRetainsReceiptUntilCanonicalDownloadSucceeds() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        let pending = try await fixture.preview()
        var body = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture.planData(pending, applied: true)) as? [String: Any])
        var target = try XCTUnwrap(JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(fixture.review.lease.snapshot.target)) as? [String: Any])
        target["id"] = pending.definition.targetId
        body["target"] = target
        let applied = try JSONSerialization.data(withJSONObject: body)
        MockURLProtocol.handler = { request in
            if request.url?.path.hasSuffix("/apply") == true {
                return ClozeConversionFixture.response(request, data: applied)
            }
            throw URLError(.notConnectedToInternet)
        }
        await fixture.session.apply()
        XCTAssertNotNil(fixture.session.error)
        XCTAssertNil(fixture.session.completedTargetID)
        XCTAssertNotNil(try fixture.session.storage.load().first?.receipt)
        XCTAssertFalse(fixture.session.pending?.rejected ?? true)
        let receipt = fixture.session.pending?.receipt
        await fixture.session.retry()
        XCTAssertEqual(fixture.session.pending?.receipt, receipt)
        XCTAssertNil(fixture.session.completedTargetID)
    }

    @MainActor
    func testMissingDownloadedSourceDoesNotTrapAnAppliedConversion() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        XCTAssertNoThrow(try fixture.session.verifyDownloadedCards([fixture.card()], targetID: "target"))
        XCTAssertNoThrow(try fixture.session.verifyDownloadedCards([fixture.review.card], targetID: "target"))
        XCTAssertThrowsError(try fixture.session.verifyDownloadedCards([fixture.review.card], targetID: "different"))
    }

    @MainActor
    func testConflictWithFailedStatusLookupRetainsTheUncertainReceipt() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        _ = try await fixture.preview()
        MockURLProtocol.handler = { request in
            if request.httpMethod == "POST" {
                return ClozeConversionFixture.response(request, status: 409, data: Data("{\"message\":\"Conflict\"}".utf8))
            }
            throw URLError(.networkConnectionLost)
        }
        await fixture.session.apply()
        XCTAssertFalse(fixture.session.pending?.rejected ?? true)
        XCTAssertNotNil(try fixture.session.storage.load().first?.receipt)
    }

    @MainActor
    func testConflictForAppliedPlanRecoversCanonicalTarget() async throws {
        try await verifyAppliedConflict(deleted: false)
    }

    @MainActor
    func testDeletedConvertedTargetAllowsDiscardingTheCompletedRequest() async throws {
        try await verifyAppliedConflict(deleted: true)
    }

    @MainActor
    private func verifyAppliedConflict(deleted: Bool) async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        let pending = try await fixture.preview()
        let plan = try fixture.planData(pending, applied: true)
        var target = try XCTUnwrap(JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(fixture.review.lease.snapshot.target)) as? [String: Any])
        target["id"] = pending.definition.targetId
        let targets = try JSONSerialization.data(withJSONObject: ["targets": deleted ? [] : [target]])
        MockURLProtocol.handler = { request in
            if request.httpMethod == "POST" {
                return ClozeConversionFixture.response(request, status: 409, data: Data("{\"message\":\"Conversion conflict\"}".utf8))
            }
            if request.httpMethod == "PUT" { return ClozeConversionFixture.response(request, data: plan) }
            if request.url?.path == "/api/study/cloze-pilot" { return ClozeConversionFixture.response(request, data: targets) }
            throw URLError(.notConnectedToInternet)
        }
        await fixture.session.apply()
        XCTAssertEqual(fixture.session.pending?.rejected, deleted)
        XCTAssertNil(fixture.session.completedTargetID)
        if deleted {
            await fixture.session.reset()
            XCTAssertNil(fixture.session.pending)
        } else {
            XCTAssertNotNil(try fixture.session.storage.load().first?.receipt)
        }
    }

    @MainActor
    func testRetryUsesUpdatedCredentialWithoutChangingReceipt() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        _ = try await fixture.preview()
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await fixture.session.apply()
        let saved = try XCTUnwrap(fixture.session.storage.load().first)
        fixture.review.store.api.setAccessToken("renewed-owner")
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer renewed-owner")
            throw URLError(.networkConnectionLost)
        }
        await fixture.session.retry()
        XCTAssertEqual(try fixture.session.storage.load().first, saved)
    }

    @MainActor
    func testRecoveryBackupPreservesSubmittedReceiptExactly() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        _ = try await fixture.preview()
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await fixture.session.apply()
        let storage = fixture.session.storage
        let original = try Data(contentsOf: storage.file)
        XCTAssertNotNil(try storage.load().first?.receipt)
        await fixture.session.recover()
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: storage.root, includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try Data(contentsOf: backup), original)
    }

    @MainActor
    func testAccountSwitchCannotSubmitSavedConversion() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        let pending = try await fixture.preview()
        fixture.review.store.deactivate()
        MockURLProtocol.handler = { _ in XCTFail("Old account must not send"); throw URLError(.badURL) }
        await fixture.session.apply()
        XCTAssertEqual(try fixture.session.storage.load().first, pending)
    }

    @MainActor
    func testCorruptStorageRequiresExplicitRecoveryAndPreservesOriginal() async throws {
        let fixture = try ClozeConversionFixture()
        defer { try? FileManager.default.removeItem(at: fixture.review.root) }
        _ = try await fixture.preview()
        let storage = fixture.session.storage
        let original = Data("damaged".utf8)
        try original.write(to: storage.file)
        await fixture.session.load()
        XCTAssertTrue(fixture.session.needsRecovery)
        await fixture.session.recover()
        XCTAssertFalse(fixture.session.needsRecovery)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: storage.root, includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try Data(contentsOf: backup), original)
    }
}
