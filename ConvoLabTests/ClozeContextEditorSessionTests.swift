import XCTest
@testable import ConvoLab

final class ClozeContextEditorSessionTests: XCTestCase {
    override func tearDown() { MockURLProtocol.handler = nil; super.tearDown() }

    @MainActor
    func testAuthoringRecordsExposureWithoutAReviewOrRotationAndSurvivesRelaunch() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let event = try outbox.recordAuthoringExposure(targetID: "target")
        XCTAssertEqual(event.kind, .preview)
        XCTAssertNil(event.contextId)
        XCTAssertTrue(outbox.state.prompts.isEmpty)
        XCTAssertEqual(outbox.state.progress["lease"]?.rotation.remainingContextIds, ["a", "b"])
        XCTAssertEqual(outbox.state.progress["lease"]?.cards["card"]?.state, fixture.card.state)
        XCTAssertFalse(try XCTUnwrap(outbox.state.progress["lease"]).separated(cardID: "card", at: event.shownAt))
        let audio = try outbox.recordAuthoringExposure(targetID: "target", audio: true)
        XCTAssertEqual(audio.kind, .audio)
        XCTAssertEqual(outbox.state.pending.count, 2)
        outbox.deactivate()
        try outbox.activate(userID: 1)
        XCTAssertEqual(outbox.state.pending.map(\.event.id), [event.id, audio.id])
        XCTAssertThrowsError(try outbox.recordAuthoringExposure(targetID: "target", at: fixture.lease.expiresAt.addingTimeInterval(1)))
        XCTAssertEqual(outbox.state.pending.count, 2)
        XCTAssertEqual(try fixture.store.reviewOutbox.pendingDeliverableCount(), 0)
    }

    @MainActor
    func testEditingPersistsLocallyAndAccountChangeRejectsFurtherWrites() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        let id = try XCTUnwrap(editor.selectedID)
        var content = try XCTUnwrap(editor.selected?.content)
        content.sentence = "雨で試合を延期しました。"
        XCTAssertTrue(content.selectOccurrence("延期しました", at: 0))
        editor.edit(content)
        XCTAssertEqual(try editor.storage.load().first?.content, content)
        let reopened = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        XCTAssertEqual(try reopened.storage.load().first?.context.id, id)
        fixture.store.accountActivationGeneration += 1
        content.sentence = "Must not be saved"
        editor.edit(content)
        XCTAssertNotNil(editor.error)
        XCTAssertNotEqual(try editor.storage.load().first?.content.sentence, content.sentence)
    }

    @MainActor
    func testLostSaveRetainsExactMutationAndBlocksEditingUntilRetryAcknowledges() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        let original = try XCTUnwrap(editor.selected)
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await editor.change(.save)
        let pending = try XCTUnwrap(editor.selected?.pendingChange)
        XCTAssertEqual(pending.expectedVersion, 0)
        XCTAssertEqual(pending.content, original.content)
        editor.edit(.init(sentence: "Blocked while the request is unresolved"))
        XCTAssertEqual(editor.selected?.content, original.content)
        var canonical = original.context
        canonical.editorVersion = 1
        let acknowledged = canonical
        let expectedVersion = pending.expectedVersion
        let expectedAction = pending.action.rawValue
        let expectedSentence = pending.content?.sentence
        MockURLProtocol.handler = { request in
            let actual = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(actual["expectedVersion"] as? Int, expectedVersion)
            XCTAssertEqual(actual["action"] as? String, expectedAction)
            XCTAssertEqual((actual["content"] as? [String: Any])?["sentence"] as? String, expectedSentence)
            return try Self.response(request, context: acknowledged)
        }
        await editor.change(.save)
        XCTAssertNil(editor.error)
        XCTAssertNil(editor.selected?.pendingChange)
        XCTAssertEqual(editor.selected?.context.editorVersion, 1)
        XCTAssertNil(try editor.storage.load().first?.pendingChange)
    }

    @MainActor
    func testRejectedGenerationUnlocksDraftWithoutDiscardingText() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        var draft = try XCTUnwrap(editor.selected)
        draft.content.sentence = "雨で試合を延期しました。"
        draft.generation = .init(id: "rejected-job", expectedVersion: 0, kind: .reading)
        try editor.persist(draft)
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
        }
        await editor.generate(.reading)
        XCTAssertNotNil(editor.error)
        XCTAssertFalse(editor.locked)
        XCTAssertNil(editor.selected?.generation)
        XCTAssertEqual(editor.selected?.content, draft.content)
        XCTAssertNil(try editor.storage.load().first?.generation)
    }

    @MainActor
    func testPollingKeepsQueuedIdentityAndRejectsUnknownStatusesWithoutReplacingDraft() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        var draft = try XCTUnwrap(editor.selected)
        let request = ClozeGenerationInput(id: "job", expectedVersion: 0, kind: .reading)
        draft.generation = request
        try editor.persist(draft)
        let context = draft.context
        let queued = "{\"id\":\"job\",\"contextId\":\"\(context.id)\",\"expectedVersion\":0,\"kind\":\"reading\",\"status\":\"queued\",\"error\":null}"
        MockURLProtocol.handler = { request in try Self.response(request, context: context, generation: queued) }
        await editor.checkGeneration()
        XCTAssertNil(editor.error)
        XCTAssertEqual(editor.selected?.generation, request)
        MockURLProtocol.handler = { request in try Self.response(request, context: context,
            generation: queued.replacingOccurrences(of: "queued", with: "future-status")) }
        await editor.checkGeneration()
        XCTAssertNotNil(editor.error)
        XCTAssertEqual(editor.selected?.generation, request)
        XCTAssertEqual(editor.selected?.content, draft.content)
        var ready = context
        ready.editorVersion = 1
        ready.draft?.reading = "generated reading"
        let generated = ready
        MockURLProtocol.handler = { request in try Self.response(request, context: generated,
            generation: queued.replacingOccurrences(of: "queued", with: "ready")) }
        await editor.checkGeneration()
        XCTAssertNil(editor.error)
        XCTAssertNil(editor.selected?.generation)
        XCTAssertEqual(editor.selected?.content.reading, "generated reading")
    }

    @MainActor
    func testLostGenerationRequestReusesIdentityWithoutSavingAnotherDraft() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        var saved = try XCTUnwrap(editor.selected?.context)
        saved.editorVersion = 1
        let canonical = saved
        let contextID = canonical.id
        MockURLProtocol.handler = { request in
            if request.url?.lastPathComponent == "generations" { throw URLError(.networkConnectionLost) }
            return try Self.response(request, context: canonical)
        }
        await editor.generate(.speech)
        let job = try XCTUnwrap(editor.selected?.generation)
        let id = job.id
        XCTAssertEqual(job.expectedVersion, 1)
        XCTAssertNotNil(editor.error)
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.lastPathComponent, "generations")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(body["id"] as? String, id)
            XCTAssertEqual(body["expectedVersion"] as? Int, 1)
            XCTAssertEqual(body["kind"] as? String, "speech")
            let generation = "{\"id\":\"\(id)\",\"contextId\":\"\(contextID)\",\"expectedVersion\":1,\"kind\":\"speech\",\"status\":\"queued\",\"error\":null}"
            return try Self.response(request, context: canonical, generation: generation)
        }
        await editor.generate(.speech)
        XCTAssertNil(editor.error)
        XCTAssertEqual(editor.selected?.generation, job)
        XCTAssertEqual(editor.selected?.context.editorVersion, 1)
    }

    @MainActor
    func testEditingAndAdoptingPreserveContextOrderAcrossRelaunch() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        let first = try XCTUnwrap(editor.selected?.context)
        await editor.add()
        let second = try XCTUnwrap(editor.selected?.context)
        editor.workspace = .init(target: .init(id: "target", label: "word", sense: "sense"), contexts: [first, second])
        await editor.select(first)
        editor.edit(.init(sentence: "Updated first example"))
        XCTAssertEqual(editor.drafts.map(\.context.id), [first.id, second.id])
        XCTAssertEqual(try editor.storage.load().map(\.context.id), [first.id, second.id])
        var updated = first
        updated.editorVersion = 1
        try editor.adopt(updated)
        XCTAssertEqual(editor.workspace?.contexts.map(\.id), [first.id, second.id])
        XCTAssertEqual(try editor.storage.load().map(\.context.id), [first.id, second.id])
    }

    @MainActor
    func testDefinitiveRejectionsKeepTextEditableAndSuccessfulRemovalClosesTheDraft() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        for status in [422, 409] {
            MockURLProtocol.handler = { request in
                (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                 Data("{\"message\":\"Fix the content or reload the current version\"}".utf8))
            }
            await editor.change(.save)
            XCTAssertNil(editor.selected?.pendingChange)
            XCTAssertNotNil(editor.error)
            editor.edit(.init(sentence: "Preserved correction \(status)"))
            XCTAssertEqual(editor.selected?.content.sentence, "Preserved correction \(status)")
        }
        var removed = try XCTUnwrap(editor.selected?.context)
        removed.editorVersion = 2
        removed.removedAt = "2026-12-07T00:00:00Z"
        let response = removed
        MockURLProtocol.handler = { request in try Self.response(request, context: response) }
        await editor.change(.remove)
        XCTAssertNil(editor.error)
        XCTAssertNil(editor.selectedID)
        XCTAssertNil(editor.selected)
        XCTAssertTrue(try editor.storage.load().isEmpty)
    }

    @MainActor
    func testLostPublicationResponseInvalidatesLeaseBeforeSending() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        XCTAssertNotEqual(fixture.store.clozeStudy.outbox.state.progress["lease"]?.requiresRefresh, true)
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await editor.change(.publish)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.progress["lease"]?.requiresRefresh, true)
        XCTAssertEqual(editor.selected?.pendingChange?.action, .publish)
        XCTAssertNotNil(editor.error)
        fixture.store.clozeStudy.outbox.deactivate()
        try fixture.store.clozeStudy.outbox.activate(userID: 1)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.progress["lease"]?.requiresRefresh, true)
    }

    @MainActor
    func testAlternativeLinesStayEditableButSavePayloadDropsBlankLines() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        var content = try XCTUnwrap(editor.selected?.content)
        content.acceptedAnswers = ["延期した", "", " 延期しました ", ""]
        editor.edit(content)
        XCTAssertEqual(editor.selected?.content.acceptedAnswers?.joined(separator: "\n"), "延期した\n\n 延期しました \n")
        MockURLProtocol.handler = { _ in throw URLError(.networkConnectionLost) }
        await editor.change(.save)
        XCTAssertEqual(editor.selected?.pendingChange?.content?.acceptedAnswers, ["延期した", "延期しました"])
        XCTAssertEqual(editor.selected?.content.acceptedAnswers, content.acceptedAnswers)
    }

    @MainActor
    func testUnknownSourceRevisionCannotCopyAndPreviewRevealAddsAnUngradedExposure() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        MockURLProtocol.handler = { _ in XCTFail("Unknown source revision must not submit a copy"); throw URLError(.badURL) }
        XCTAssertNil(fixture.card.revision)
        await editor.copy(fixture.card, audioMatches: false)
        XCTAssertNotNil(editor.error)
        XCTAssertNil(editor.selected?.pendingChange)
        let count = fixture.store.clozeStudy.outbox.state.pending.count
        XCTAssertTrue(editor.revealPreview())
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.count, count + 1)
        XCTAssertEqual(fixture.store.clozeStudy.outbox.state.pending.last?.event.kind, .preview)
        XCTAssertEqual(try fixture.store.reviewOutbox.pendingDeliverableCount(), 0)
    }

    @MainActor
    func testExplicitRecoveryPreservesDamagedDraftBytes() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        await editor.add()
        let damaged = Data("damaged local text".utf8)
        try damaged.write(to: editor.storage.file)
        await editor.load()
        XCTAssertTrue(editor.needsDraftRecovery)
        await editor.recoverDrafts()
        XCTAssertFalse(editor.needsDraftRecovery)
        XCTAssertTrue(try editor.storage.load().isEmpty)
        let backups = try FileManager.default.contentsOfDirectory(at: editor.storage.file.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), damaged)
        await editor.add()
        XCTAssertEqual(try editor.storage.load().count, 1)
    }

    private nonisolated static func response(_ request: URLRequest, context: ClozeEditableContext,
                                             generation: String? = nil) throws -> (HTTPURLResponse, Data) {
        let content = try JSONEncoder().encode(context)
        let prefix = generation.map { "{\"generation\":\($0),\"context\":" } ?? "{\"context\":"
        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(prefix.utf8) + content + Data("}".utf8))
    }

    @MainActor
    private func client() -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
    }
}
