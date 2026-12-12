import Foundation
import XCTest
@testable import ConvoLab

@MainActor
final class JournalPracticeRequestTests: XCTestCase {
    private var directory: URL!
    private var store: JournalStore!
    private let entryID = "01arz3ndektsv4rrffq69g5fav"
    private let analysisID = "01arz3ndektsv4rrffq69g5faw"
    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://journal.test")!, session: URLSession(configuration: configuration))
        api.setAccessToken("test-token")
        store = JournalStore(api: api, userID: 1, storageRoot: directory)
        try FileManager.default.createDirectory(at: store.storage.directory, withIntermediateDirectories: true)
        MockURLProtocol.deferredHandler = nil
        MockURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
    }
    override func tearDown() async throws {
        MockURLProtocol.handler = nil
        try? FileManager.default.removeItem(at: directory)
    }
    func testAcknowledgedReplayClearsDiskEvenWhenANewerSessionIsAlreadyLoaded() async throws {
        let model = await makeModel()
        model.session = session(version: 4)
        model.draft.sessionID = entryID
        model.reply = "  たのしかったです。\n"
        await model.send("answer")
        let requestID = try XCTUnwrap(model.draft.pending?.requestId)
        let reopened = await makeModel()
        XCTAssertEqual(reopened.draft.pending?.requestId, requestID)
        reopened.session = session(version: 8)
        let response = try JSONEncoder().encode(JournalResource(data: session(version: 5)))
        MockURLProtocol.handler = { request in
            let sent = try JSONDecoder().decode(PracticeRequest.self, from: Self.body(request))
            XCTAssertEqual(sent.requestId, requestID)
            XCTAssertEqual(sent.text, "  たのしかったです。\n")
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }
        await reopened.retry()
        XCTAssertEqual(reopened.session?.version, 8)
        XCTAssertNil(reopened.draft.pending)
        let final = await makeModel()
        XCTAssertNil(final.draft.pending)
    }
    func testUnsentAnswerIsDiscardedOnlyWhenLeavingIsAcknowledged() async throws {
        let model = await makeModel()
        model.session = session(version: 4)
        model.reply = "書きかけ"
        model.draft.replies["other"] = "別の下書き"
        await model.send("next")
        XCTAssertEqual(model.reply, "書きかけ")
        XCTAssertNil(model.draft.pending?.text)
        let response = try JSONEncoder().encode(JournalResource(data: session(version: 5)))
        MockURLProtocol.handler = { request in
            let sent = try JSONDecoder().decode(PracticeRequest.self, from: Self.body(request))
            XCTAssertEqual(sent.action, "next")
            XCTAssertNil(sent.text)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }
        await model.retry()
        let reopened = await makeModel()
        XCTAssertEqual(reopened.draft.replies, ["other": "別の下書き"])
    }

    func testRetriedFinishCannotDiscardANewerAnswer() async throws {
        let model = await makeModel()
        model.session = session(version: 4)
        model.reply = "書きかけ"
        await model.send("finish")
        model.session = session(version: 8)
        model.reply = "新しい答え"
        let response = try JSONEncoder().encode(JournalResource(data: session(version: 5)))
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }
        await model.retry()
        XCTAssertNil(model.draft.pending)
        XCTAssertEqual(model.reply, "新しい答え")
    }

    func testRestartDropsOldAnswersEvenAfterLostFinishResponseAndRefresh() async throws {
        let model = await makeModel()
        model.session = session(version: 4)
        model.reply = "前の答え"
        await model.send("finish")
        model.session = session(version: 6, phase: "complete")
        let finish = try JSONEncoder().encode(JournalResource(data: session(version: 5, phase: "complete")))
        let restart = try JSONEncoder().encode(JournalResource(data: session(version: 7, phase: "topics")))
        MockURLProtocol.handler = { request in
            let sent = try JSONDecoder().decode(PracticeRequest.self, from: Self.body(request))
            let data = sent.action == "finish" ? finish : restart
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        await model.retry()
        XCTAssertEqual(model.session?.version, 6)
        await model.send("restart")
        let reopened = await makeModel()
        reopened.session = session(version: 8)
        XCTAssertTrue(reopened.draft.replies.isEmpty)
        XCTAssertTrue(reopened.reply.isEmpty)
    }

    func testRejectedVersionRefreshesWhileKeepingTheEditableAnswer() async throws {
        let model = await makeModel()
        model.session = session(version: 4)
        model.reply = "書きかけの答え"
        let response = try JSONEncoder().encode(JournalResource(data: session(version: 7)))
        MockURLProtocol.handler = { request in
            if request.httpMethod == "POST" {
                return (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data("{\"message\":\"Practice changed\"}".utf8))
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, response)
        }
        await model.send("answer")
        XCTAssertNil(model.draft.pending)
        XCTAssertEqual(model.session?.version, 7)
        XCTAssertEqual(model.reply, "書きかけの答え")
    }
    func testReopeningBusyPracticeDoesNotRaceAnInFlightRequest() async {
        let model = await makeModel()
        model.session = session(version: 4, busy: true)
        model.sending = true
        MockURLProtocol.handler = { _ in
            XCTFail("An in-flight operation must finish before another starts")
            throw URLError(.cancelled)
        }
        await model.openPractice()
        await model.refresh()
        await model.retry()
        await model.watch()
        XCTAssertTrue(model.sending)
        XCTAssertFalse(model.shouldWatch)
        XCTAssertEqual(model.session?.version, 4)
        model.sending = false
        XCTAssertTrue(model.shouldWatch)
        model.error = "Offline"
        XCTAssertFalse(model.shouldWatch)
    }
    func testCancelledAutosaveKeepsTheComposerAvailableForTheNewerReply() async {
        let model = await makeModel()
        model.session = session(version: 4)
        model.reply = "書きかけ"
        let superseded = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await model.flush()
        }
        let saved = await superseded.value
        XCTAssertFalse(saved)
        XCTAssertNil(model.error)
        XCTAssertTrue(model.interactive)
        model.reply = "書き上げた答え"
        let latest = await model.flush()
        XCTAssertTrue(latest)
        let reopened = await makeModel()
        reopened.session = session(version: 4)
        XCTAssertEqual(reopened.reply, "書き上げた答え")
    }

    func testFailedSaveKeepsTheAnswerAndSpecificRecoveryMessageWithoutSending() async throws {
        let model = await makeModel()
        model.session = session(version: 4)
        model.reply = "保存したい答え"
        try FileManager.default.removeItem(at: store.storage.directory)
        MockURLProtocol.handler = { _ in
            XCTFail("A reply must be saved before it is sent")
            throw URLError(.cancelled)
        }
        await model.send("answer")
        XCTAssertEqual(model.reply, "保存したい答え")
        XCTAssertNotNil(model.draft.pending)
        XCTAssertEqual(model.error, "Your reply could not be saved on this device. Keep this screen open and retry.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.storage.directory.path))
    }
    func testWarmupStaysSilentAndAnImmediateTapJoinsTheSamePreparation() async throws {
        let model = await makeModel()
        let deferred = LockedDeferredResponse()
        let started = expectation(description: "Prepare topics once")
        MockURLProtocol.deferredHandler = { request, completion in
            if request.url?.path.hasSuffix("/practice") == true {
                started.fulfill()
                deferred.hold(completion)
            } else {
                completion(.failure(URLError(.notConnectedToInternet)))
            }
        }
        defer { MockURLProtocol.deferredHandler = nil }
        let warm = Task { await model.warmTopics() }
        await fulfillment(of: [started], timeout: 3)
        XCTAssertNil(model.session)
        XCTAssertFalse(model.busy)
        let tapped = expectation(description: "Learner opens the invitation")
        let tap = Task {
            tapped.fulfill()
            await model.prepare()
        }
        await fulfillment(of: [tapped], timeout: 3)
        XCTAssertTrue(model.sending)
        let reply = try JSONEncoder().encode(JournalResource(data: session(version: 2)))
        deferred.succeed(with: (HTTPURLResponse(url: URL(string: "https://journal.test")!, statusCode: 200, httpVersion: nil, headerFields: nil)!, reply))
        await warm.value
        await tap.value
        XCTAssertEqual(model.session?.version, 2)
        XCTAssertNil(model.error)
    }

    func testWarmupFailureLeavesInvitationUsable() async {
        let model = await makeModel()
        await model.warmTopics()
        XCTAssertNil(model.session)
        XCTAssertNil(model.error)
        XCTAssertFalse(model.busy)
        await model.prepare()
        XCTAssertNotNil(model.error)
    }

    func testFinishedWarmupOpensFreshStateWithoutPreparingTwice() async throws {
        let model = await makeModel()
        let warmed = try JSONEncoder().encode(JournalResource(data: session(version: 1)))
        let current = try JSONEncoder().encode(JournalResource(data: session(version: 2)))
        let prepared = expectation(description: "Warm-up posts once")
        MockURLProtocol.handler = { request in
            if request.httpMethod == "POST" { prepared.fulfill() }
            let data = request.httpMethod == "POST" ? warmed : current
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        await model.warmTopics()
        XCTAssertNil(model.session)
        await model.openPractice()
        await fulfillment(of: [prepared], timeout: 2)
        XCTAssertEqual(model.session?.version, 2)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.introduction, .settled)
    }

    func testRetryAfterOfflineResumeOnlyReloadsTheSavedPractice() async throws {
        let model = await makeModel()
        model.draft.sessionID = entryID
        await model.openPractice()
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.preparation)
        let current = try JSONEncoder().encode(JournalResource(data: session(version: 3)))
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, current)
        }
        await model.retry()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.session?.version, 3)
    }

    func testPreparingDuringSelectionGivesWayToRecoveryOnFailure() async throws {
        let model = await makeModel()
        let state = PracticeState(phase: "topics", topics: [PracticeTopic(id: "second", title: "B", kind: "optional", reason: "Word order")],
                                  topicsReady: true, topicIds: [], topicIndex: 0, lesson: nil, turns: [])
        model.session = PracticeSession(id: entryID, entryId: entryID, analysisId: analysisID, replyRevision: 0,
                                        version: 1, busy: false, error: nil, pendingText: nil, state: state)
        model.selected = ["second"]
        let deferred = LockedDeferredResponse()
        let started = expectation(description: "Selecting a point")
        MockURLProtocol.deferredHandler = { _, completion in
            deferred.hold(completion)
            started.fulfill()
        }
        defer { MockURLProtocol.deferredHandler = nil }
        let submit = Task { await model.send("select") }
        await fulfillment(of: [started], timeout: 3)
        XCTAssertEqual(model.preparation, .lesson)
        XCTAssertFalse(model.interactive)
        deferred.succeed(with: (HTTPURLResponse(url: URL(string: "https://journal.test")!, statusCode: 503,
                                              httpVersion: nil, headerFields: nil)!, Data()))
        await submit.value
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.preparation)
        XCTAssertEqual(model.draft.pending?.topicIds, ["second"])
        XCTAssertEqual(model.selected, ["second"])
    }

    private func makeModel() async -> PracticeModel {
        let entry = JournalEntryModel(id: entryID, store: store)
        let analysis = JournalAnalysis(id: analysisID, sourceVersion: 1, status: .ready, result: nil, error: nil, updatedAt: "")
        let model = PracticeModel(entry: entry, analysis: analysis)
        await model.restore()
        return model
    }
    private func session(version: Int, busy: Bool = false, phase: String = "exercise") -> PracticeSession {
        PracticeSession(id: entryID, entryId: entryID, analysisId: analysisID, replyRevision: 0, version: version, busy: busy, error: nil, pendingText: nil,
            state: PracticeState(phase: phase, topics: [], topicsReady: true, topicIds: [], topicIndex: 0, lesson: nil, turns: []))
    }
    nonisolated private static func body(_ request: URLRequest) throws -> Data {
        if let data = request.httpBody { return data }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }
}
