import Foundation
import SwiftData
import XCTest
@testable import ConvoLab

extension StudyStoreTests {
    @MainActor
    func testReviewRefreshDownloadsEveryRotatingSentenceForOfflineReplay() async throws {
        let requests = LockedRequestPaths()
        let fixture = try makeRotatingMediaFixture(requests)
        defer { fixture.removeMediaFixture() }

        let refreshed = try await fixture.store.refreshSession()

        XCTAssertTrue(refreshed)
        XCTAssertEqual(requests.values, ["/api/study/session/start", "/api/study/media/batch"])
        try await assertOfflineSentenceAudio(fixture)
        try fixture.store.mediaCache.clearDownloadedMedia()
        XCTAssertEqual(fixture.store.preparedCardCount, 0)
    }

    @MainActor
    func testReplacementRecordingsInvalidateOfflineReadinessBeforeTheNextDownload() async throws {
        let fixture = try ClozeReviewFixture()
        defer { fixture.removeMediaFixture() }
        fixture.store.markPrepared(cards: [fixture.card])
        XCTAssertEqual(fixture.store.preparedCardCount, 1)

        try fixture.cacheSentenceAudio { "/api/media-assets/\(ClientIdentifier.ulid())/content" }

        XCTAssertEqual(fixture.store.preparedCardCount, 0)
    }

    @MainActor
    func testOfflineDownloadDuringLessonIncludesSavedRotatingReviews() async throws {
        let requests = LockedRequestPaths()
        let fixture = try makeRotatingMediaFixture(requests)
        defer { fixture.removeMediaFixture() }
        let store = fixture.store
        try await store.refreshSession(preparesMedia: false)
        XCTAssertEqual(requests.values, ["/api/study/session/start"])
        XCTAssertEqual(store.preparedCardCount, 0)
        XCTAssertTrue(store.beginLessonSessionPresentation())

        try await store.refreshOfflineReserve(
            userID: 1, activationGeneration: store.accountActivationGeneration, clearingOtherRecords: true
        )

        XCTAssertTrue(store.cards.isEmpty)
        XCTAssertEqual(try store.localCardRepository.activeCards(userID: 1).map(\.id), [fixture.card.id])
        XCTAssertEqual(requests.values.count { $0 == "/api/study/media/batch" }, 1)
        try await assertOfflineSentenceAudio(fixture)
    }

    @MainActor
    func testOfflineDownloadSkipsRotatingReviewDeletedDuringLesson() async throws {
        let requests = LockedRequestPaths()
        let fixture = try makeRotatingMediaFixture(requests, reviewDeleted: true)
        defer { fixture.removeMediaFixture() }
        let store = fixture.store
        try await store.refreshSession(preparesMedia: false)
        XCTAssertTrue(store.beginLessonSessionPresentation())

        try await store.refreshOfflineReserve(
            userID: 1, activationGeneration: store.accountActivationGeneration, clearingOtherRecords: true
        )

        XCTAssertTrue(requests.values.contains("/api/study/cards/card"))
        XCTAssertFalse(requests.values.contains("/api/study/media/batch"))
        XCTAssertTrue(try store.localCardRepository.activeCards(userID: 1).isEmpty)
        XCTAssertTrue(store.clozeOfflinePreparationErrors.isEmpty)
    }

    @MainActor
    private func makeRotatingMediaFixture(
        _ requests: LockedRequestPaths, reviewDeleted: Bool = false
    ) throws -> ClozeReviewFixture {
        let fixture = try ClozeReviewFixture(client: makeClient { _ in throw URLError(.badURL) })
        try fixture.cacheSentenceAudio { "/api/media-assets/\(ClientIdentifier.ulid().lowercased())/content" }
        let session = try sessionResponseData(cards: [fixture.card])
        let card = try StorageCodec.encoder.encode(fixture.card)
        let reserve = try JSONSerialization.data(withJSONObject: [
            "cards": [], "reserveDays": 5,
            "generatedAt": ISO8601Milliseconds.string(from: .now),
            "horizonEndsAt": ISO8601Milliseconds.string(from: .now.addingTimeInterval(432_000)),
        ])
        MockURLProtocol.handler = { request in
            requests.append(request.url?.path ?? "")
            switch request.url?.path {
            case "/api/study/session/start": return Self.response(data: session)
            case "/api/study/offline-reserve": return Self.response(data: reserve)
            case "/api/study/cards/card":
                if reviewDeleted { return Self.response(statusCode: 404, data: Data(#"{"message":"Deleted"}"#.utf8)) }
                return Self.response(data: card)
            case "/api/study/media/batch":
                let ids = try JSONDecoder().decode([String: [String]].self, from: requestBody(request))["ids"] ?? []
                let items = ids.map { ["id": $0, "mimeType": "audio/mpeg", "data": Data($0.utf8).base64EncodedString()] }
                return Self.response(data: try JSONSerialization.data(withJSONObject: ["items": items]))
            default: throw URLError(.badURL)
            }
        }
        return fixture
    }

    @MainActor
    private func assertOfflineSentenceAudio(_ fixture: ClozeReviewFixture) async throws {
        MockURLProtocol.handler = { _ in
            XCTFail("Offline replay should not make any requests")
            throw URLError(.notConnectedToInternet)
        }
        let store = fixture.store
        XCTAssertEqual(store.preparedCardCount, 1)
        let cache = MediaCache(initialUserID: 1, api: store.api, context: ModelContext(fixture.container))
        let lease = try store.clozeStudy.outbox.lease("media-lease")
        var recordings = Set<URL>()
        for context in lease.snapshot.contexts {
            let card = ClozePromptProjection.frozenCard(fixture.card, context: context)
            let remote = try XCTUnwrap(card.presentation.back.audioURL)
            let local = try XCTUnwrap(cache.localURL(for: remote))
            let playable = await store.playableMediaURL(for: remote)
            XCTAssertEqual(playable, local)
            XCTAssertEqual(try Data(contentsOf: local), Data(remote.deletingLastPathComponent().lastPathComponent.utf8))
            recordings.insert(local)
        }
        XCTAssertEqual(recordings.count, fixture.lease.snapshot.contexts.count)
        let state = store.clozeStudy.outbox.state
        XCTAssertTrue(state.prompts.isEmpty)
        XCTAssertTrue(state.playbacks.isEmpty)
        XCTAssertTrue(state.pending.isEmpty)
    }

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
        try fixture.cacheSentenceAudio { audio }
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

private extension ClozeReviewFixture {
    func cacheSentenceAudio(url: () -> String) throws {
        let snapshot = lease.snapshot
        let contexts = snapshot.contexts.map { context in
            ClozePreparedSnapshot.Context(id: context.id, revision: context.revision, evidenceVersion: context.evidenceVersion,
                bundle: .init(prompt: context.bundle.prompt,
                    answer: context.bundle.answer.replacingObjectValues(["answerAudio": .object(["url": .string(url())])])))
        }
        try store.clozeStudy.outbox.cache(.init(id: "media-lease", issuedAt: lease.issuedAt, expiresAt: lease.expiresAt,
            snapshot: .init(version: snapshot.version, target: snapshot.target, productionCardId: snapshot.productionCardId,
                rotation: snapshot.rotation, cards: snapshot.cards, contexts: contexts, exposures: snapshot.exposures)))
    }

    func removeMediaFixture() {
        MockURLProtocol.handler = nil
        try? store.mediaCache.clearDownloadedMedia()
        store.deactivate()
        try? FileManager.default.removeItem(at: root)
    }
}
