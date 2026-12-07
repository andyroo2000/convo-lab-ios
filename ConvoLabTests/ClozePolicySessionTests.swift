import XCTest
@testable import ConvoLab

final class ClozePolicySessionTests: XCTestCase {
    override func tearDown() { MockURLProtocol.handler = nil; super.tearDown() }

    @MainActor
    func testDefaultsAndPerCardOverridesRoundTripWithoutChangingRoles() throws {
        var policy = try ClozeLearningPolicy.decode(.object(["separationHours": .number(48)]))
        XCTAssertEqual(policy.path, .productionFirst)
        XCTAssertEqual(policy.separationHours, 48)
        policy.roles = ["duplicate": "duplicate_production", "reading": "reading"]
        policy.keep("duplicate", enabled: true)
        policy.keep("duplicate", enabled: true)
        XCTAssertEqual(policy.keepCardIds, ["duplicate"])
        policy.keep("duplicate", enabled: false)
        XCTAssertEqual(policy.roles["duplicate"], "duplicate_production")
        let value = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(policy))
        XCTAssertEqual(try ClozeLearningPolicy.decode(value), policy)
        XCTAssertThrowsError(try ClozeLearningPolicy.decode(.object(["path": .string("future-path")])))
    }

    @MainActor
    func testLostSaveInvalidatesReadinessAndPreservesVersionAndDraftForRetry() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = try ClozePolicySession(store: fixture.store, targetID: "target")
        session.target = fixture.lease.snapshot.target
        session.policy.keepMeaning = true
        // Loading the settings screen records its preview and initializes local progress.
        try fixture.store.clozeStudy.outbox.recordAuthoringExposure(targetID: "target")
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await session.save()
        XCTAssertNotNil(session.error)
        XCTAssertTrue(session.policy.keepMeaning)
        XCTAssertEqual(session.target?.policyVersion, 1)
        XCTAssertTrue(try XCTUnwrap(fixture.store.clozeStudy.outbox.state.progress["lease"]).requiresRefresh == true)
        let data = try targetData(fixture.lease.snapshot.target, policy: session.policy)
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "PUT")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer original")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(body["expectedVersion"] as? Int, 1)
            XCTAssertEqual((body["settings"] as? [String: Any])?["keepMeaning"] as? Bool, true)
            return Self.response(request, data: data)
        }
        await session.save()
        XCTAssertNil(session.error)
        XCTAssertTrue(session.saved)
        XCTAssertEqual(session.target?.policyVersion, 2)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.count, 1)
    }

    @MainActor
    func testMismatchedResponseAndAccountChangeCannotReplaceSettings() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = try ClozePolicySession(store: fixture.store, targetID: "target")
        session.target = fixture.lease.snapshot.target
        session.policy.keepListening = true
        try fixture.store.clozeStudy.outbox.recordAuthoringExposure(targetID: "target")
        let data = try targetData(fixture.lease.snapshot.target, policy: session.policy, id: "other")
        MockURLProtocol.handler = { request in Self.response(request, data: data) }
        await session.save()
        XCTAssertNotNil(session.error)
        XCTAssertEqual(session.target?.id, "target")
        XCTAssertEqual(session.target?.policyVersion, 1)
        fixture.store.accountActivationGeneration += 1
        MockURLProtocol.handler = { _ in XCTFail("Old account must not send requests"); throw URLError(.cancelled) }
        await session.save()
        XCTAssertFalse(session.saved)
    }

    @MainActor
    func testMissingSiblingDetailsFailBeforeExposingText() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = try ClozePolicySession(store: fixture.store, targetID: "target")
        let original = fixture.lease.snapshot.target
        session.target = .init(id: original.id, label: original.label, sense: original.sense, timeZone: original.timeZone,
            policy: original.policy, policyVersion: 1, evidence: original.evidence,
            cards: [.init(id: "missing", kind: "recognition", dueAt: nil, role: "reading", policyReason: nil, availableAt: nil)])
        MockURLProtocol.handler = { request in Self.response(request, data: Data("{\"cards\":[]}".utf8)) }
        await session.showCards()
        XCTAssertNotNil(session.error)
        XCTAssertTrue(session.cards.isEmpty)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.pending.isEmpty)
    }

    @MainActor
    func testLoadingRecordsPreviewBeforePublishingTargetAndKeepsCanonicalPolicy() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = try ClozePolicySession(store: fixture.store, targetID: "target")
        let encoded = try StorageCodec.encoder.encode(fixture.lease.snapshot.target)
        let data = Data("{\"targets\":[".utf8) + encoded + Data("]}".utf8)
        MockURLProtocol.handler = { request in Self.response(request, data: data) }
        await session.load()
        XCTAssertNil(session.error)
        XCTAssertEqual(session.target?.id, "target")
        XCTAssertEqual(session.policy.separationHours, 24)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.last?.event.kind, .preview)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.prompts.isEmpty)
    }

    @MainActor
    func testConflictRetainsDraftAndSaveRequiresInitializedReadiness() async throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let session = try ClozePolicySession(store: fixture.store, targetID: "target")
        session.target = fixture.lease.snapshot.target
        session.policy.keepMeaning = true
        MockURLProtocol.handler = { _ in XCTFail("Missing progress must fail closed"); throw URLError(.cancelled) }
        await session.save()
        XCTAssertNotNil(session.error)
        try fixture.store.clozeStudy.outbox.recordAuthoringExposure(targetID: "target")
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
        }
        await session.save()
        XCTAssertTrue(session.policy.keepMeaning)
        XCTAssertEqual(session.target?.policyVersion, 1)
        XCTAssertFalse(session.saved)
        session.savedPolicy = session.policy
        XCTAssertTrue(session.saved)
        session.policy.keepMeaning = false
        XCTAssertFalse(session.saved)
    }

    @MainActor
    private func fixture() throws -> ClozeReviewFixture {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        api.setAccessToken("original")
        return try ClozeReviewFixture(client: api)
    }

    @MainActor
    private func targetData(_ target: ClozeTarget, policy: ClozeLearningPolicy, id: String = "target") throws -> Data {
        let encoded = try StorageCodec.encoder.encode(target)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["policyVersion"] = 2
        object["id"] = id
        object["policy"] = try JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(policy))
        return try JSONSerialization.data(withJSONObject: ["target": object])
    }

    nonisolated private static func response(_ request: URLRequest, data: Data) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
    }
}
