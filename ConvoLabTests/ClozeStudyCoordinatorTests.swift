import XCTest
@testable import ConvoLab

final class ClozeStudyCoordinatorTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.handler = nil
        MockURLProtocol.deferredHandler = nil
        super.tearDown()
    }

    @MainActor
    func testPreparationRetriesStableIdentityWithoutRecordingExposure() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = ClozeStudyCoordinator(api: client(), root: root)
        coordinator.activate(userID: 1)
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!, Data())
        }
        do { _ = try await coordinator.prepare(targetID: "target"); XCTFail("Expected unavailable network") }
        catch let APIClientError.rejected(status, _) { XCTAssertEqual(status, 503) }
        let identity = try XCTUnwrap(coordinator.outbox.state.preparing["target"])
        XCTAssertEqual(identity, identity.lowercased())
        let template = try leaseJSON()
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.lastPathComponent, identity)
            let data = Data(template.replacingOccurrences(of: "lease-id", with: identity).utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let prepared = try await coordinator.prepare(targetID: "target")
        XCTAssertEqual(prepared.id, identity)
        XCTAssertEqual(coordinator.outbox.state.leaseIDs["target"], identity)
        XCTAssertTrue(coordinator.outbox.state.pending.isEmpty)
        XCTAssertTrue(coordinator.outbox.state.prompts.isEmpty)
    }

    @MainActor
    func testReservationRetriesAcrossRelaunchAndOnlyStoresServerAuthorization() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let api = client()
        let coordinator = ClozeStudyCoordinator(api: api, root: root)
        coordinator.activate(userID: 1)
        let lease = try fixture()
        try coordinator.outbox.cache(lease)
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!, Data())
        }
        do { try await coordinator.reserveIntroduction(lease: lease, cardID: "card", scope: .init(pileID: "quartet")); XCTFail("Expected network failure") }
        catch let APIClientError.rejected(status, _) { XCTAssertEqual(status, 503) }
        let identity = try XCTUnwrap(coordinator.outbox.state.introductionRequests["lease-id:card"])
        XCTAssertEqual(identity, identity.lowercased())
        let restored = ClozeStudyCoordinator(api: api, root: root)
        restored.activate(userID: 1)
        let reserved = ISO8601Milliseconds.string(from: lease.issuedAt)
        let expires = ISO8601Milliseconds.string(from: lease.expiresAt)
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.lastPathComponent, identity)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(body["scope"] as? [String: String], ["pileId": "quartet"])
            let data = Data("{\"reservation\":{\"id\":\"\(identity)\",\"cardId\":\"card\",\"leaseId\":\"lease-id\",\"reservedAt\":\"\(reserved)\",\"expiresAt\":\"\(expires)\"}}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        try await restored.reserveIntroduction(lease: lease, cardID: "card", scope: .init(pileID: "quartet"))
        XCTAssertEqual(restored.outbox.state.progress["lease-id"]?.introductions["card"], lease.issuedAt)
        XCTAssertTrue(restored.outbox.state.introductionRequests.isEmpty)
        XCTAssertTrue(restored.outbox.state.pending.isEmpty)
    }

    @MainActor
    func testAccountSwitchAndRecoveryDiscardInFlightPreparation() async throws {
        for recover in [false, true] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let coordinator = ClozeStudyCoordinator(api: client(), root: root)
            coordinator.activate(userID: 1)
            try respondToPreparation {
                if recover { XCTAssertNotNil(try coordinator.recover()) }
                else { coordinator.activate(userID: 2) }
            }
            do { _ = try await coordinator.prepare(targetID: "target"); XCTFail("Expected stale response cancellation") }
            catch is CancellationError {}
            XCTAssertEqual(coordinator.outbox.activeUserID, recover ? 1 : 2)
            XCTAssertTrue(coordinator.outbox.state.leaseIDs.isEmpty)
            XCTAssertTrue(coordinator.outbox.state.preparing.isEmpty)
        }
    }

    @MainActor
    func testPermanentPreparationRejectionClearsIdentityButAuthenticationKeepsIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = ClozeStudyCoordinator(api: client(), root: root)
        coordinator.activate(userID: 1)
        for status in [401, 429, 503, 404, 409, 410, 422] {
            MockURLProtocol.handler = { request in
                (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data())
            }
            do { _ = try await coordinator.prepare(targetID: "target"); XCTFail("Expected rejection") }
            catch let APIClientError.rejected(actual, _) { XCTAssertEqual(actual, status) }
            XCTAssertEqual(coordinator.outbox.state.preparing["target"] == nil, [404, 409, 410, 422].contains(status))
        }
    }

    @MainActor
    func testReservationRejectionInvalidatesLeaseAndRefreshPrunesIntent() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = ClozeStudyCoordinator(api: client(), root: root)
        coordinator.activate(userID: 1)
        let lease = try fixture()
        try coordinator.outbox.cache(lease)
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data())
        }
        do { try await coordinator.reserveIntroduction(lease: lease, cardID: "card"); XCTFail("Expected rejection") }
        catch let APIClientError.rejected(status, _) { XCTAssertEqual(status, 409) }
        XCTAssertEqual(coordinator.outbox.state.progress[lease.id]?.requiresRefresh, true)
        XCTAssertTrue(coordinator.outbox.state.introductionRequests.isEmpty)
        try coordinator.outbox.update { $0.introductionRequests["lease-id:other"] = "old-intent" }
        let template = try leaseJSON()
        MockURLProtocol.handler = { request in
            let data = Data(template.replacingOccurrences(of: "lease-id", with: request.url!.lastPathComponent).utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let refreshed = try await coordinator.prepare(targetID: "target")
        XCTAssertNotEqual(refreshed.id, lease.id)
        XCTAssertTrue(coordinator.outbox.state.introductionRequests.isEmpty)
        XCTAssertNil(coordinator.outbox.state.progress[lease.id])
    }

    @MainActor
    func testLateReservationCannotRecreateDiscardedLeaseProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = ClozeStudyCoordinator(api: client(), root: root)
        coordinator.activate(userID: 1)
        let lease = try fixture()
        try coordinator.outbox.cache(lease)
        let replacement = ClozePreparedLease(id: "replacement", issuedAt: lease.issuedAt,
            expiresAt: lease.expiresAt, snapshot: lease.snapshot)
        let reserved = ISO8601Milliseconds.string(from: lease.issuedAt)
        let expires = ISO8601Milliseconds.string(from: lease.expiresAt)
        MockURLProtocol.deferredHandler = { request, complete in
            Task { @MainActor in
                do {
                    try coordinator.outbox.cache(replacement)
                    let id = request.url!.lastPathComponent
                    let data = Data("{\"reservation\":{\"id\":\"\(id)\",\"cardId\":\"card\",\"leaseId\":\"lease-id\",\"reservedAt\":\"\(reserved)\",\"expiresAt\":\"\(expires)\"}}".utf8)
                    complete(.success((HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)))
                } catch { complete(.failure(error)) }
            }
        }
        do { try await coordinator.reserveIntroduction(lease: lease, cardID: "card"); XCTFail("Expected stale lease") }
        catch ClozeProjectionError.unavailable {}
        XCTAssertEqual(coordinator.outbox.state.leaseIDs["target"], "replacement")
        XCTAssertNil(coordinator.outbox.state.progress[lease.id])
        XCTAssertTrue(coordinator.outbox.state.introductionRequests.isEmpty)
    }

    @MainActor
    private func respondToPreparation(beforeReply: @escaping @MainActor () throws -> Void) throws {
        let template = try leaseJSON()
        MockURLProtocol.deferredHandler = { request, complete in
            Task { @MainActor in
                do {
                    try beforeReply()
                    let data = Data(template.replacingOccurrences(of: "lease-id", with: request.url!.lastPathComponent).utf8)
                    complete(.success((HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)))
                } catch { complete(.failure(error)) }
            }
        }
    }

    @MainActor
    private func client() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
    }

    @MainActor
    private func fixture() throws -> ClozePreparedLease {
        let at = ISO8601Milliseconds.canonicalDate(.now)
        let evidence = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(ClozeProductionRun()))
        let target = ClozeTarget(id: "target", label: "延期", sense: "postpone", timeZone: "UTC", policy: .null,
            policyVersion: 1, evidence: .object(["productionRun": evidence]), cards: [])
        return .init(id: "lease-id", issuedAt: at, expiresAt: at.addingTimeInterval(86400),
            snapshot: .init(version: 1, target: target, productionCardId: "card",
                rotation: .init(cycle: 1, remainingContextIds: [], lastContextId: nil), cards: [], contexts: [], exposures: []))
    }

    @MainActor
    private func leaseJSON() throws -> String {
        let data = try StorageCodec.encoder.encode(fixture())
        return "{\"lease\":" + String(decoding: data, as: UTF8.self) + "}"
    }
}
