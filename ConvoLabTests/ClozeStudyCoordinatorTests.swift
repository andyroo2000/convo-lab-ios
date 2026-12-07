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
        do { _ = try await coordinator.prepare(targetID: "target"); XCTFail("Expected unavailable network") } catch {}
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
        do { try await coordinator.reserveIntroduction(lease: lease, cardID: "card"); XCTFail("Expected network failure") } catch {}
        let identity = try XCTUnwrap(coordinator.outbox.state.introductionRequests["lease-id:card"])
        XCTAssertEqual(identity, identity.lowercased())
        let restored = ClozeStudyCoordinator(api: api, root: root)
        restored.activate(userID: 1)
        let reserved = ISO8601Milliseconds.string(from: lease.issuedAt)
        let expires = ISO8601Milliseconds.string(from: lease.expiresAt)
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.lastPathComponent, identity)
            let data = Data("{\"reservation\":{\"id\":\"\(identity)\",\"cardId\":\"card\",\"leaseId\":\"lease-id\",\"reservedAt\":\"\(reserved)\",\"expiresAt\":\"\(expires)\"}}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        try await restored.reserveIntroduction(lease: lease, cardID: "card")
        XCTAssertEqual(restored.outbox.state.progress["lease-id"]?.introductions["card"], lease.issuedAt)
        XCTAssertTrue(restored.outbox.state.introductionRequests.isEmpty)
        XCTAssertTrue(restored.outbox.state.pending.isEmpty)
    }

    @MainActor
    func testAccountSwitchDiscardsInFlightPreparation() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let coordinator = ClozeStudyCoordinator(api: client(), root: root)
        coordinator.activate(userID: 1)
        let template = try leaseJSON()
        MockURLProtocol.deferredHandler = { request, complete in
            Task { @MainActor in
                coordinator.activate(userID: 2)
                let data = Data(template.replacingOccurrences(of: "lease-id", with: request.url!.lastPathComponent).utf8)
                complete(.success((HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)))
            }
        }
        do { _ = try await coordinator.prepare(targetID: "target"); XCTFail("Expected stale response cancellation") }
        catch is CancellationError {}
        XCTAssertEqual(coordinator.outbox.activeUserID, 2)
        XCTAssertTrue(coordinator.outbox.state.leaseIDs.isEmpty)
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
