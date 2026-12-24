import Foundation
import SwiftData
import XCTest
@testable import ConvoLab

extension StudyStoreTests {
    @MainActor
    func testDashboardShowsLowerDueCountWhileTheCardFeedIsStillPending() async throws {
        let sync = try await startDashboardSync(localCount: 1_345)
        let store = sync.store
        defer { sync.close() }
        let originalIDs = store.cards.map(\.id)
        XCTAssertEqual(store.dashboardCounts.reviewRemaining, 1_345)

        await sync.answerOverview()

        XCTAssertEqual(store.syncStatus, .syncing)
        XCTAssertEqual(store.dashboardCounts, StudySessionCounts(failedDue: 3, reviewRemaining: 2, newRemaining: 4))
        XCTAssertEqual(store.sessionCounts.reviewRemaining, 1_345)
        XCTAssertEqual(store.cards.map(\.id), originalIDs)
        XCTAssertNil(store.overview)
        XCTAssertNil(store.lastSessionRefreshAt)
        XCTAssertEqual(store.pendingOfflineReviewCount, 0)

        await sync.finish()

        XCTAssertEqual(store.syncStatus, .idle)
        XCTAssertEqual(store.dashboardCounts, store.sessionCounts)
        XCTAssertEqual(store.dashboardCounts.reviewRemaining, 1)
        XCTAssertEqual(store.cards.map(\.id), ["current"])
        XCTAssertNotNil(store.lastSessionRefreshAt)
    }

    @MainActor
    func testReplacedDashboardRequestCannotPublishForAnotherAccount() async throws {
        let sync = try await startDashboardSync(localCount: 7)
        defer { sync.close() }
        sync.store.startDashboardRefresh()
        XCTAssertTrue(sync.refresh.isCancelled)
        sync.store.activate(userID: 2)

        await sync.answerOverview()
        await sync.finish()

        XCTAssertNil(sync.store.syncingDashboardCounts)
        XCTAssertEqual(sync.store.dashboardCounts, sync.store.sessionCounts)
    }

    @MainActor
    func testDashboardRequestFailureKeepsLocalCountsAndDoesNotFailSync() async throws {
        let sync = try await startDashboardSync(localCount: 7)
        defer { sync.close() }

        await sync.answerOverview(statusCode: 503)

        XCTAssertEqual(sync.store.dashboardCounts.reviewRemaining, 7)
        XCTAssertNil(sync.store.overviewRefreshErrorMessage)
        await sync.finish()
        XCTAssertEqual(sync.store.syncStatus, .idle)
        XCTAssertEqual(sync.store.dashboardCounts.reviewRemaining, 1)
    }

    @MainActor
    func testDashboardKeepsNewerOverviewWhenSwitchingTabsDuringCatchUp() async throws {
        let sync = try await startDashboardSync(localCount: 7)
        defer { sync.close() }
        await sync.answerOverview()

        let timeTab = Task { await sync.store.refreshOverview() }
        await waitUntil { sync.overview.hasPendingResponse }
        guard sync.overview.hasPendingResponse else {
            timeTab.cancel()
            await sync.finish()
            return XCTFail("Expected the Time tab's overview request")
        }
        sync.overview.succeed(with: Self.response(data: Data(
            #"{"dueCount":1,"failedDueCount":1,"newCount":3,"reviewCount":2,"newCardsPerDay":20}"#.utf8
        )))
        await timeTab.value
        XCTAssertEqual(sync.store.dashboardCounts, StudySessionCounts(failedDue: 1, reviewRemaining: 1, newRemaining: 3))
        XCTAssertEqual(sync.store.sessionCounts.reviewRemaining, 7)
        await sync.finish()
        XCTAssertEqual(sync.store.dashboardCounts, sync.store.sessionCounts)
    }

    @MainActor
    func testDashboardDiscardsResponseAfterReviewQueueChanges() async throws {
        let sync = try await startDashboardSync(localCount: 7)
        defer { sync.close() }
        sync.store.reviewOutboxRevision &+= 1

        await sync.answerOverview()

        XCTAssertEqual(sync.store.dashboardCounts, sync.store.sessionCounts)
        XCTAssertEqual(sync.store.dashboardCounts.reviewRemaining, 7)
        await sync.finish()
    }

    @MainActor
    private func startDashboardSync(localCount: Int) async throws -> DashboardSync {
        let feed = LockedDeferredResponse()
        let overview = LockedDeferredResponse()
        let session = try sessionResponseData(cards: [makeCard(id: "current", expression: "今日")])
        let client = makeDeferredClient { request, completion in
            switch request.url?.path {
            case "/api/sync/feed": feed.hold(completion)
            case "/api/study/overview": overview.hold(completion)
            case "/api/study/session/start": completion(.success(Self.response(data: session)))
            case "/api/study/known-kanji":
                completion(.success(Self.response(data: Data(
                    #"{"version":0,"kanji":[],"manualKanji":[],"wanikani":{"connected":false,"lastSyncedAt":null}}"#.utf8
                ))))
            case "/api/study/offline-reserve":
                completion(.success(Self.response(data: Data(
                    #"{"cards":[],"reserveDays":7,"generatedAt":"2099-08-01T12:00:00.000Z","horizonEndsAt":"2099-08-08T12:00:00.000Z"}"#.utf8
                ))))
            default: completion(.failure(URLError(.badURL)))
            }
        }
        let container = try Persistence.makeContainer(inMemory: true)
        let cards = (0..<localCount).map { makeCard(id: "local-\($0)", expression: "昨日") }
        try StudyCardLocalRepository(context: container.mainContext).replaceActiveSession(with: cards, userID: 1)
        let store = makeEditorStore(container: container, client: client)
        let task = Task { await store.synchronize(refreshDashboard: true) }
        await waitUntil { feed.hasPendingResponse && overview.hasPendingResponse }
        guard feed.hasPendingResponse, overview.hasPendingResponse,
              let refresh = store.dashboardRefreshTask else {
            task.cancel()
            store.deactivate()
            MockURLProtocol.deferredHandler = nil
            XCTFail("Expected the dashboard and card feed requests to overlap")
            throw URLError(.timedOut)
        }
        return DashboardSync(store: store, feed: feed, overview: overview, task: task, refresh: refresh)
    }

    @MainActor
    private struct DashboardSync {
        let store: StudyStore
        let feed: LockedDeferredResponse
        let overview: LockedDeferredResponse
        let task: Task<Void, Never>
        let refresh: Task<Void, Never>

        func answerOverview(statusCode: Int = 200) async {
            overview.succeed(with: StudyStoreTests.response(statusCode: statusCode, data: Data(
                #"{"dueCount":2,"failedDueCount":3,"failedCount":8,"newCount":4,"reviewCount":5,"newCardsPerDay":20}"#.utf8
            )))
            await refresh.value
        }

        func finish() async {
            feed.succeed(with: StudyStoreTests.response(data: Data(
                #"{"data":[],"meta":{"next_checkpoint":0,"has_more":false}}"#.utf8
            )))
            await task.value
        }

        func close() {
            MockURLProtocol.deferredHandler = nil
            store.deactivate()
        }
    }
}
