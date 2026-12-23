import XCTest
@testable import ConvoLab

final class ClozeContextEditorSessionTests: XCTestCase {
    override func tearDown() { MockURLProtocol.handler = nil; super.tearDown() }

    @MainActor
    func testReviewSentenceBracketsKeepScalarOffsetsAndRequireMatchingAudio() async throws {
        let sentence = "🌧️雨で雨。"
        let content = ClozeContextContent(sentence: sentence, reading: sentence, translation: "Rain.",
                                          audioAssetID: "clip", audioText: sentence)
        let parsed = try XCTUnwrap(content.replacingSentence("🌧️雨で[雨]。"))
        XCTAssertEqual(parsed.reviewSentence, "🌧️雨で[雨]。")
        XCTAssertEqual(parsed.blankStart, "🌧️雨で".unicodeScalars.count)
        XCTAssertNil(parsed.reviewValidationError)
        XCTAssertNil(content.replacingSentence("[雨]で[雨]。"))
        XCTAssertNil(content.replacingSentence("雨で雨。"))
        var wrongAudio = parsed
        wrongAudio.audioText = "Other sentence"
        XCTAssertNotNil(wrongAudio.reviewValidationError)
    }

    @MainActor
    func testReviewEditPreservesShownAttemptAndPublishesOnlyAfterGradeAcrossRestart() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let outbox = fixture.store.clozeStudy.outbox
        let session = ClozeReviewSession()
        await session.begin(card: fixture.card, practice: false, store: fixture.store)
        try session.reveal(store: fixture.store)
        let prompt = try XCTUnwrap(session.prompt)
        let receipts = outbox.state.pending.map(\.event.id)
        let saved = try await saveReviewFixture(fixture, prompt: prompt)
        XCTAssertEqual(outbox.state.pending.map(\.event.id), receipts)
        XCTAssertEqual(outbox.state.prompts["target"]?.event.id, prompt.event.id)
        XCTAssertEqual(outbox.state.progress["lease"]?.cards["card"]?.state, fixture.card.state)
        XCTAssertNil(outbox.nextReviewEdit)
        XCTAssertEqual(outbox.state.edits.count, 1)
        outbox.deactivate()
        try outbox.activate(userID: 1)
        XCTAssertEqual(outbox.state.edits.first?.attemptID, prompt.event.attemptId)
        let grade = try session.grade(.good, store: fixture.store)
        XCTAssertFalse(grade.practice)
        XCTAssertEqual(grade.event.attemptId, prompt.event.attemptId)
        XCTAssertNil(outbox.nextReviewEdit)
        try await flushReviewFixture(outbox, saved: saved, attempt: prompt.event.attemptId)
        XCTAssertTrue(outbox.state.edits.isEmpty)
        XCTAssertTrue(outbox.state.pending.isEmpty)
        XCTAssertEqual(outbox.state.progress["lease"]?.requiresRefresh, true)
        XCTAssertEqual(outbox.state.progress["lease"]?.cards["card"]?.state, grade.after.state)
        XCTAssertThrowsError(try outbox.requireCurrent(prompt))
    }

    @MainActor
    private func saveReviewFixture(_ fixture: ClozeReviewFixture, prompt: ClozeFrozenPrompt) async throws -> ClozeEditableContext {
        let content = ClozeContextContent(sentence: "雨で延期した。", blankStart: 2, blankLength: 4,
            reading: "雨で延期した。", translation: "Postponed due to rain.", audioAssetID: "clip", audioText: "雨で延期した。")
        let id = try XCTUnwrap(prompt.event.contextId)
        let shown = ClozeEditableContext(id: id, targetId: "target", revision: 1, editorVersion: 5, published: content)
        let other = ClozeEditableContext(id: "other", targetId: "target", revision: 1, editorVersion: 7, published: .init())
        let details = ClozeContextWorkspace(target: .init(id: "target", label: "延期する", sense: "postpone"), contexts: [other, shown])
        MockURLProtocol.handler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, try JSONEncoder().encode(details))
        }
        let editor = try ClozeContextEditorSession(store: fixture.store, targetID: "target", root: fixture.root.appending(path: "drafts"))
        var updated = try await editor.openReview(prompt)
        XCTAssertEqual(updated, content)
        updated.cue = "postpone"
        let saved = ClozeEditableContext(id: id, targetId: "target", revision: 1, editorVersion: 6, draft: updated, published: content)
        MockURLProtocol.handler = { request in
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(input["action"] as? String, "save")
            XCTAssertEqual(input["expectedVersion"] as? Int, 5)
            XCTAssertEqual(request.url?.lastPathComponent, id)
            return try Self.response(request, context: saved)
        }
        try await editor.saveReview(updated, prompt: prompt)
        return saved
    }

    @MainActor
    private func flushReviewFixture(_ outbox: ClozeOfflineOutbox, saved: ClozeEditableContext, attempt: String) async throws {
        let published = ClozeEditableContext(id: saved.id, targetId: "target", revision: 2, editorVersion: 7, published: saved.draft)
        let id = saved.id
        MockURLProtocol.handler = { request in
            if request.url?.lastPathComponent == "events" {
                let body = "{\"outcome\":{\"attemptId\":\"\(attempt)\",\"status\":\"graded\",\"invalidatedReviewIds\":[]}}"
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            let input = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            XCTAssertEqual(input["action"] as? String, "publish")
            XCTAssertEqual(input["expectedVersion"] as? Int, 6)
            XCTAssertEqual(request.url?.lastPathComponent, id)
            return try Self.response(request, context: published)
        }
        try await outbox.flush { _ in XCTAssertNil(outbox.nextReviewEdit) }
    }

    @MainActor
    func testPendingEditPreservesOpenReviewThenBlocksNewPromptsUntilResolved() async throws {
        let fixture = try ClozeReviewFixture(client: client())
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        fixture.store.api.setAccessToken("owner")
        let outbox = fixture.store.clozeStudy.outbox
        let hidden = try outbox.begin(targetID: "target", cardID: "card")
        let id = try XCTUnwrap(hidden.event.contextId)
        let edit = ClozeReviewEdit.Change.context(id: id, version: 7, content: .init(sentence: "雨で延期した。"))
        XCTAssertThrowsError(try outbox.queueEdit(edit, for: hidden))
        let prompt = try outbox.reveal(targetID: "target")
        XCTAssertThrowsError(try outbox.queueEdit(.context(id: "wrong", version: 7, content: .init()), for: prompt))
        try outbox.queueEdit(edit, for: prompt)
        XCTAssertEqual(fixture.store.clozeSessionCards([fixture.card]).count, 1)
        XCTAssertEqual(try outbox.begin(targetID: "target", cardID: "card").event.id, prompt.event.id)
        try outbox.abandon(targetID: "target")
        XCTAssertTrue(fixture.store.clozeSessionCards([fixture.card], allowsPreparation: true).isEmpty)
        let snapshot = ClozeOfflineQueueSnapshot(cards: [fixture.card], outbox: outbox, at: .now)
        XCTAssertFalse(snapshot.isPrepared(fixture.card))
        XCTAssertThrowsError(try outbox.begin(targetID: "target", cardID: "card"))
        try outbox.discardRejectedEdit(XCTUnwrap(outbox.state.edits.first))
        XCTAssertEqual(outbox.state.edits.count, 1)
        let attempt = prompt.event.attemptId
        MockURLProtocol.handler = { request in
            let event = request.url?.lastPathComponent == "events"
            let body = "{\"outcome\":{\"attemptId\":\"\(attempt)\",\"status\":\"revealed\",\"invalidatedReviewIds\":[]}}"
            return (HTTPURLResponse(url: request.url!, statusCode: event ? 200 : 403, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        try await outbox.flush { _ in }
        let rejected = try XCTUnwrap(outbox.state.edits.first)
        XCTAssertNotNil(rejected.rejection)
        XCTAssertNil(outbox.nextReviewEdit)
        try outbox.discardRejectedEdit(rejected)
        XCTAssertTrue(outbox.state.edits.isEmpty)
        XCTAssertEqual(outbox.state.progress["lease"]?.cards["card"]?.state, fixture.card.state)
        XCTAssertEqual(outbox.state.outcomes[attempt]?.status, "revealed")
    }

    @MainActor
    func testReopeningSiblingBeforeRatingPreservesBothEditsAndExpectedRevision() async throws {
        let fixture = try ClozeReviewFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let outbox = fixture.store.clozeStudy.outbox
        let sibling = StudyCard(id: "reading", noteId: nil, revision: 7, cardType: "recognition",
            prompt: .object(["cueText": .string("雨")]), answer: .object(["expression": .string("雨")]),
            state: fixture.card.state, answerAudioSource: nil, createdAt: .now, updatedAt: .now)
        var snapshot = fixture.lease.snapshot
        snapshot.cards.append(.init(id: "reading", card: sibling, schedule: .object([:]), contentRevision: 7))
        try outbox.cache(.init(id: "new", issuedAt: fixture.lease.issuedAt, expiresAt: fixture.lease.expiresAt, snapshot: snapshot))
        _ = try outbox.begin(targetID: "target", cardID: "reading", practice: true)
        let prompt = try outbox.reveal(targetID: "target")
        var first = StudyCardDraft(card: outbox.siblingForEditing(prompt))
        first.answerMeaning = "Rain"
        try outbox.queueSiblingEdit(first, for: prompt)
        var second = StudyCardDraft(card: outbox.siblingForEditing(prompt))
        second.notes = "Weather"
        try outbox.queueSiblingEdit(second, for: prompt)
        let edited = outbox.siblingForEditing(prompt)
        XCTAssertEqual(edited.revision, 7)
        XCTAssertEqual(StudyCardDraft(card: edited).answerMeaning, "Rain")
        XCTAssertEqual(StudyCardDraft(card: edited).notes, "Weather")
        XCTAssertEqual(outbox.state.edits.count, 1)
        XCTAssertEqual(outbox.state.prompts["target"]?.card.answer, sibling.answer)
    }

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
