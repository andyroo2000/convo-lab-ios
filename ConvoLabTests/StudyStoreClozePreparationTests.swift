import Foundation
import XCTest
@testable import ConvoLab

extension StudyStoreTests {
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
