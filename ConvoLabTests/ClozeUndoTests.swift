import XCTest
@testable import ConvoLab

final class ClozeUndoTests: XCTestCase {
    override func tearDown() { MockURLProtocol.handler = nil; super.tearDown() }

    @MainActor
    func testQueuedUndoSurvivesRelaunchAndRetainsExposureAndParentPhases() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let grade = try grade(fixture)
        let before = try XCTUnwrap(outbox.state.progress["lease"])
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        XCTAssertEqual(outbox.state.undos.count, 1)
        XCTAssertEqual(outbox.state.pending.count, 3)
        XCTAssertNil(ClozePendingActivity.next(in: outbox.state))
        XCTAssertEqual(outbox.state.progress["lease"]?.exposures["card"]?.exposedAt, before.exposures["card"]?.exposedAt)
        XCTAssertEqual(outbox.state.progress["lease"]?.rotation.remainingContextIds, before.rotation.remainingContextIds)
        XCTAssertTrue(outbox.state.progress["lease"]?.requiresRefresh == true)
        outbox.deactivate()
        try outbox.activate(userID: 1)
        XCTAssertEqual(outbox.state.undos.first?.attemptID, grade.event.attemptId)
        XCTAssertTrue(outbox.pendingTargetIDs.contains("target"))
        XCTAssertTrue(ClozeLocalRetention.referencedLeases(outbox.state).contains("lease"))
    }

    @MainActor
    func testParentsUploadBeforeUndoAndCanonicalPullBeforeAcknowledgement() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let grade = try grade(fixture)
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        MockURLProtocol.handler = { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            if request.url?.path == "/api/study/reviews/undo" {
                XCTAssertNotNil(body["reviewLogId"])
                return Self.response(request, code: 404, data: Data("{\"message\":\"Study review not found.\"}".utf8))
            }
            let id = try XCTUnwrap(body["attemptId"] as? String)
            let status = body["reviewedAt"] == nil ? "revealed" : "graded"
            return Self.response(request, data: Data("{\"outcome\":{\"attemptId\":\"\(id)\",\"status\":\"\(status)\",\"reason\":null,\"invalidatedReviewIds\":[]}}".utf8))
        }
        var reconciled: [String] = []
        try await outbox.flush { outcome in
            reconciled.append(outcome.status)
            if outcome.status == "undone" {
                XCTAssertTrue(outbox.state.pending.isEmpty)
                XCTAssertEqual(outbox.state.undos.count, 1)
                XCTAssertEqual(outcome.invalidatedReviewIds, [grade.event.attemptId])
            }
        }
        XCTAssertEqual(reconciled.last, "undone")
        XCTAssertEqual(reconciled.count, 4)
        XCTAssertTrue(outbox.state.undos.isEmpty)
    }

    @MainActor
    func testLostAcknowledgementAndCanonicalFailureRetainUndoForRetry() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let grade = try grade(fixture)
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        try outbox.update { $0.pending = [] }
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        do { try await outbox.flush { _ in }; XCTFail("Expected a lost response") } catch {}
        XCTAssertEqual(outbox.state.undos.count, 1)
        MockURLProtocol.handler = { request in Self.response(request, code: 404, data: Data("{\"message\":\"Study review not found.\"}".utf8)) }
        do { try await outbox.flush { _ in throw URLError(.notConnectedToInternet) }; XCTFail("Expected canonical pull failure") } catch {}
        XCTAssertEqual(outbox.state.undos.count, 1)
        try await outbox.flush { _ in }
        XCTAssertTrue(outbox.state.undos.isEmpty)
    }

    @MainActor
    func testNotLatestRejectionIsRetainedAndChangedIdentityIsRejected() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let grade = try grade(fixture)
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        try outbox.update { $0.pending = [] }
        MockURLProtocol.handler = { request in Self.response(request, code: 409, data: Data("{\"message\":\"Only the latest review can be undone.\"}".utf8)) }
        try await outbox.flush { _ in XCTFail("A rejection is not an acknowledgement") }
        let pending = try XCTUnwrap(outbox.state.undos.first)
        XCTAssertNotNil(pending.rejection)
        XCTAssertThrowsError(try outbox.update {
            $0.undos[0] = .init(targetID: "other", leaseID: pending.leaseID, attemptID: pending.attemptID,
                cardID: pending.cardID, timeZone: pending.timeZone)
        })
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        XCTAssertNil(outbox.state.undos.first?.rejection)
    }

    @MainActor
    func testSuccessfulResponseMustMatchReviewAndCanonicalCard() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let pending = ClozePendingUndo(targetID: "target", leaseID: "lease", attemptID: "attempt", cardID: "card", timeZone: "UTC")
        let encoded = try StorageCodec.encoder.encode(fixture.card)
        let valid = Data("{\"reviewLogId\":\"attempt\",\"card\":".utf8) + encoded + Data("}".utf8)
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer owner")
            return Self.response(request, data: valid)
        }
        let result = try await pending.send(api: fixture.store.api, token: "owner")
        XCTAssertEqual(result.status, "undone")
        let invalid = Data("{\"reviewLogId\":\"different\",\"card\":".utf8) + encoded + Data("}".utf8)
        MockURLProtocol.handler = { request in Self.response(request, data: invalid) }
        do { _ = try await pending.send(api: fixture.store.api, token: "owner"); XCTFail("Wrong review must fail closed") }
        catch APIClientError.invalidResponse {}
    }

    @MainActor
    func testUndoRestoresMissingProgressAndRefusesAnOpenPrompt() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let grade = try grade(fixture)
        try outbox.update { $0.progress["lease"] = nil }
        _ = try outbox.begin(targetID: "target", cardID: "card")
        XCTAssertThrowsError(try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card))
        try outbox.update { $0.prompts["target"] = nil; $0.progress["lease"] = nil }
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        XCTAssertTrue(outbox.state.progress["lease"]?.requiresRefresh == true)
        XCTAssertEqual(outbox.state.undos.count, 1)
    }

    @MainActor
    func testUnrelatedNotFoundDoesNotAcknowledgeUndo() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let grade = try grade(fixture)
        try outbox.queueUndo(attemptID: grade.event.attemptId, card: fixture.card)
        try outbox.update { $0.pending = [] }
        MockURLProtocol.handler = { request in Self.response(request, code: 404, data: Data("{}".utf8)) }
        try await outbox.flush { _ in XCTFail("An unrelated 404 cannot acknowledge undo") }
        XCTAssertEqual(outbox.state.undos.count, 1)
        XCTAssertNotNil(outbox.state.undos.first?.rejection)
    }

    @MainActor
    private func fixture() throws -> ClozeReviewFixture {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        api.setAccessToken("owner")
        return try ClozeReviewFixture(client: api)
    }

    @MainActor
    private func grade(_ fixture: ClozeReviewFixture) throws -> ClozeLocalGradeResult {
        let outbox = fixture.store.clozeStudy.outbox
        _ = try outbox.begin(targetID: "target", cardID: "card")
        _ = try outbox.reveal(targetID: "target")
        return try outbox.grade(targetID: "target", rating: .good)
    }

    nonisolated private static func response(_ request: URLRequest, code: Int = 200, data: Data) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, data)
    }
}
