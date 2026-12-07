import Foundation
import XCTest
@testable import ConvoLab

extension StudyStoreTests {
    @MainActor
    func testFailedContextMediaIsReportedAndRetriedWithoutConsumingAnIntroduction() async throws {
        let requests = LockedRequestPaths()
        let client = makeClient { request in
            requests.append(request.url!.path)
            throw URLError(.notConnectedToInternet)
        }
        let fixture = try ClozeReviewFixture(client: client)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let audio = "/api/study/media/\(ClientIdentifier.ulid())"
        let snapshot = fixture.lease.snapshot
        let contexts = snapshot.contexts.map { context in
            ClozePreparedSnapshot.Context(id: context.id, revision: context.revision, evidenceVersion: context.evidenceVersion,
                bundle: .init(prompt: context.bundle.prompt,
                    answer: context.bundle.answer.replacingObjectValues(["answerAudio": .object(["url": .string(audio)])])))
        }
        let lease = ClozePreparedLease(id: "media-lease", issuedAt: fixture.lease.issuedAt, expiresAt: fixture.lease.expiresAt,
            snapshot: .init(version: snapshot.version, target: snapshot.target, productionCardId: snapshot.productionCardId,
                rotation: snapshot.rotation, cards: snapshot.cards, contexts: contexts, exposures: snapshot.exposures))
        try fixture.store.clozeStudy.outbox.cache(lease)
        try await fixture.store.prepareClozeReserve([fixture.card], userID: 1,
            generation: fixture.store.accountActivationGeneration, preparesMedia: true)
        XCTAssertNotNil(fixture.store.clozeOfflinePreparationErrors["target"])
        XCTAssertFalse(requests.values.isEmpty)
        let previousCount = requests.values.count
        try await fixture.store.prepareClozeReserve([fixture.card], userID: 1,
            generation: fixture.store.accountActivationGeneration, preparesMedia: false)
        XCTAssertGreaterThan(requests.values.count, previousCount)
        fixture.store.markPrepared(cards: [fixture.card])
        XCTAssertEqual(fixture.store.preparedCardCount, 0)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.pending.isEmpty)
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.introductionRequests.isEmpty)
    }

    @MainActor
    func testOneFailedFamilyDoesNotPreventOtherFamiliesPreparing() async throws {
        let requests = LockedRequestPaths()
        let client = makeClient { request in
            requests.append(request.url!.path)
            return (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data(#"{"message":"Unavailable family"}"#.utf8))
        }
        let fixture = try ClozeReviewFixture(client: client)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: StorageCodec.encoder.encode(fixture.card)) as? [String: Any])
        data["clozeTargetId"] = "aaa-unavailable"
        data["id"] = "unavailable-card"
        let unavailable = try StorageCodec.decoder.decode(StudyCard.self, from: JSONSerialization.data(withJSONObject: data))
        try await fixture.store.prepareClozeReserve([unavailable, fixture.card], userID: 1,
            generation: fixture.store.accountActivationGeneration, preparesMedia: false)
        XCTAssertEqual(requests.values.count, 1)
        XCTAssertNotNil(fixture.store.clozeOfflinePreparationErrors["aaa-unavailable"])
        XCTAssertNil(fixture.store.clozeOfflinePreparationErrors["target"])
        let ready = ClozeOfflineQueueSnapshot(cards: [unavailable, fixture.card], outbox: fixture.store.clozeStudy.outbox, at: .now)
        XCTAssertFalse(ready.isPrepared(unavailable))
        XCTAssertTrue(ready.isPrepared(fixture.card))
        XCTAssertTrue(fixture.store.clozeStudy.outbox.state.pending.isEmpty)
    }
}
