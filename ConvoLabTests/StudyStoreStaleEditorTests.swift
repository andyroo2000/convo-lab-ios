import Foundation
import SwiftData
import XCTest
@testable import ConvoLab

extension StudyStoreTests {
    @MainActor
    func testEditingOfflineKeepsTheSameReviewAndScheduleUntilRated() async throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let date = ISO8601Milliseconds.canonicalDate(.now.addingTimeInterval(-3600))
        let first = makeCard(id: "furniture", revision: 3, expression: "これは家具です。",
                             dueAt: date, scheduler: .object(["reps": .number(4)]), masteryLevel: "guru")
        let second = makeCard(id: "cup", expression: "このカップで水を飲みます。", dueAt: date)
        let client = makeClient { _ in throw URLError(.notConnectedToInternet) }
        let store = makeEditorStore(container: container, client: client)
        defer { store.deactivate() }
        try store.localCardRepository.replaceActiveSession(with: [first, second], userID: 1)
        store.cards = [first, second]
        var draft = StudyCardDraft(card: first)
        draft.answerMeaning = "This is furniture."

        try await store.updateCard(first, draft: draft)

        let persisted = try store.localCardRepository.activeCards(userID: 1)
        for queue in [store.cards, persisted] {
            XCTAssertEqual(queue.map(\.id), [first.id, second.id])
            let edited = try XCTUnwrap(queue.first)
            XCTAssertEqual(edited.answer["meaning"]?.stringValue, draft.answerMeaning)
            XCTAssertEqual(edited.state, first.state)
            XCTAssertEqual(edited.masteryLevel, first.masteryLevel)
        }
        XCTAssertTrue(store.sessionCompletedCardIDs.isEmpty)
        XCTAssertEqual(store.pendingOfflineReviewCount, 0)
    }

    @MainActor
    func testEditMatchesLocalAliasInFirstLookAndDuringReviewSync() async throws {
        for lesson in [true, false] {
            let container = try Persistence.makeContainer(inMemory: true)
            let local = makeCard(id: "local", syncId: "server", revision: 3, expression: "これは家具です。")
            let displayed = local.replacingIdentity(id: "server", syncId: "server")
            let next = makeCard(id: "next", expression: "このカップで水を飲みます。")
            let client = makeClient { _ in throw URLError(.notConnectedToInternet) }
            let store = makeEditorStore(container: container, client: client)
            defer { store.deactivate() }
            try store.localCardRepository.replaceActiveSession(with: [next, local], userID: 1)
            if lesson { store.beginLessonSessionPresentation() }
            store.cards = [displayed, next]
            var draft = StudyCardDraft(card: displayed)
            draft.answerMeaning = "This is furniture."

            try await store.updateCard(displayed, draft: draft)

            XCTAssertEqual(store.cards.map(\.id), ["server", "next"])
            let edited = try XCTUnwrap(store.cards.first)
            XCTAssertEqual(edited.answer["meaning"]?.stringValue, draft.answerMeaning)
            XCTAssertEqual(edited.state, displayed.state)
            XCTAssertEqual(try store.currentLocalCard(for: edited).id, "local")
            XCTAssertEqual(store.pendingOfflineReviewCount, 0)
        }
    }

    @MainActor
    func testStaleEditorSnapshotSavesAgainstCanonicalLocalCard() async throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let clientID = "01J000000000000000000000SE"
        let canonicalID = clientID.lowercased()
        let staleCard = makeCard(id: clientID, expression: "同期前")
        let canonicalCard = StudyCard(
            id: canonicalID,
            syncId: canonicalID,
            noteId: staleCard.noteId,
            cardType: staleCard.cardType,
            prompt: staleCard.prompt,
            answer: staleCard.answer,
            state: staleCard.state,
            answerAudioSource: staleCard.answerAudioSource,
            createdAt: staleCard.createdAt,
            updatedAt: staleCard.updatedAt
        )
        try insertEditorCard(canonicalCard, into: container)
        let patchedPaths = LockedRequestPaths()
        let client = makeCanonicalPatchClient(card: canonicalCard, paths: patchedPaths)
        let store = makeEditorStore(container: container, client: client)
        var draft = StudyCardDraft(card: staleCard)
        draft.cueText = "同期後"
        draft.answerExpression = "同期後"
        draft.answerMeaning = "after sync"

        try await store.updateCard(staleCard, draft: draft)

        XCTAssertEqual(patchedPaths.values, ["/api/study/cards/\(canonicalID)"])
        let records = try container.mainContext.fetch(FetchDescriptor<LocalCardRecord>())
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.id, canonicalID)
        XCTAssertEqual(store.libraryCards.first?.prompt["cueText"]?.stringValue, "同期後")
        XCTAssertTrue(
            try container.mainContext.fetch(FetchDescriptor<PendingMutation>()).isEmpty
        )
    }

    @MainActor
    func testStaleEditorSyncAliasUpdatesCanonicalRecordWithoutDuplicate() async throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let staleCard = makeCard(
            id: "local-draft-id",
            syncId: "server-card-id",
            expression: "before sync"
        )
        let canonicalCard = StudyCard(
            id: "server-card-id",
            syncId: "server-card-id",
            noteId: staleCard.noteId,
            cardType: staleCard.cardType,
            prompt: staleCard.prompt,
            answer: staleCard.answer,
            state: staleCard.state,
            answerAudioSource: staleCard.answerAudioSource,
            createdAt: staleCard.createdAt,
            updatedAt: staleCard.updatedAt
        )
        container.mainContext.insert(LocalCardRecord(
            card: canonicalCard,
            userID: 1,
            queueIndex: 0,
            payload: try StorageCodec.encoder.encode(canonicalCard)
        ))
        try container.mainContext.save()
        let patchedPaths = LockedRequestPaths()
        let client = makeClient { request in
            patchedPaths.append(request.url?.path ?? "")
            throw URLError(.notConnectedToInternet)
        }
        let store = makeEditorStore(container: container, client: client)
        var draft = StudyCardDraft(card: staleCard)
        draft.cueText = "edited after sync"

        try await store.updateCard(staleCard, draft: draft)

        XCTAssertEqual(patchedPaths.values, ["/api/study/cards/server-card-id"])
        let records = try container.mainContext.fetch(FetchDescriptor<LocalCardRecord>())
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.id, "server-card-id")
        let persisted = try XCTUnwrap(records.first).payload
        XCTAssertEqual(
            try StorageCodec.decoder.decode(StudyCard.self, from: persisted).promptText,
            "edited after sync"
        )
    }

    @MainActor
    func testSyncAcknowledgementDoesNotRecreateMissingLocalCard() async throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let serverCard = makeCard(id: "missing-local-card", expression: "server response")
        container.mainContext.insert(
            PendingMutation(
                kind: "cardUpdate",
                userID: 1,
                resourceID: serverCard.id,
                payload: try StorageCodec.encoder.encode(
                    UpdateStudyCardRequest(
                        prompt: serverCard.prompt,
                        answer: serverCard.answer
                    )
                )
            )
        )
        try container.mainContext.save()
        let responseData = try StorageCodec.encoder.encode(serverCard)
        let client = makeClient { request in
            if request.httpMethod == "PATCH" {
                return (
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: 200,
                        httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]
                    )!,
                    responseData
                )
            }
            throw URLError(.notConnectedToInternet)
        }
        let store = makeEditorStore(container: container, client: client)

        await store.synchronize()

        XCTAssertEqual(
            store.syncStatus,
            .failed(
                "Card sync stopped because its local record is missing. Refresh and try again."
            )
        )
        XCTAssertTrue(
            try container.mainContext.fetch(FetchDescriptor<LocalCardRecord>()).isEmpty
        )
        let mutation = try XCTUnwrap(
            container.mainContext.fetch(FetchDescriptor<PendingMutation>()).first
        )
        XCTAssertEqual(mutation.kind, "cardUpdate")
        XCTAssertEqual(mutation.attemptCount, 1)
        XCTAssertNil(mutation.lastError)
    }

    @MainActor
    func testStaleEditorSnapshotDeletesCanonicalLocalCard() async throws {
        let container = try Persistence.makeContainer(inMemory: true)
        let clientID = "01J000000000000000000000SD"
        let canonicalID = clientID.lowercased()
        let staleCard = makeCard(id: clientID, expression: "削除")
        let canonicalCard = StudyCard(
            id: canonicalID,
            syncId: canonicalID,
            noteId: staleCard.noteId,
            cardType: staleCard.cardType,
            prompt: staleCard.prompt,
            answer: staleCard.answer,
            state: staleCard.state,
            answerAudioSource: staleCard.answerAudioSource,
            createdAt: staleCard.createdAt,
            updatedAt: staleCard.updatedAt
        )
        try insertEditorCard(canonicalCard, into: container)
        let deletedPaths = LockedRequestPaths()
        let client = makeClient { request in
            deletedPaths.append(request.url?.path ?? "")
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 204,
                    httpVersion: nil,
                    headerFields: nil
                )!,
                Data()
            )
        }
        let store = makeEditorStore(container: container, client: client)

        try await store.deleteCard(staleCard)

        XCTAssertEqual(deletedPaths.values, ["/api/study/cards/\(canonicalID)"])
        XCTAssertTrue(
            try container.mainContext.fetch(FetchDescriptor<LocalCardRecord>()).isEmpty
        )
        XCTAssertTrue(
            try container.mainContext.fetch(FetchDescriptor<PendingMutation>()).isEmpty
        )
        XCTAssertTrue(store.cards.isEmpty)
        XCTAssertTrue(store.libraryCards.isEmpty)
    }

    @MainActor
    private func makeCanonicalPatchClient(
        card: StudyCard,
        paths: LockedRequestPaths
    ) -> APIClient {
        let canonicalID = card.id
        let cardType = card.cardType
        let audioSource = card.answerAudioSource
        return makeClient { request in
            paths.append(request.url?.path ?? "")
            let body = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any]
            )
            let response: [String: Any] = [
                "id": canonicalID,
                "syncId": canonicalID,
                "noteId": NSNull(),
                "cardType": cardType,
                "prompt": try XCTUnwrap(body["prompt"]),
                "answer": try XCTUnwrap(body["answer"]),
                "state": [
                    "dueAt": NSNull(), "introducedAt": NSNull(), "failedAt": NSNull(),
                    "queueState": "new", "scheduler": NSNull(), "source": [:],
                ],
                "answerAudioSource": audioSource as Any,
                "createdAt": "2026-07-24T11:00:00Z",
                "updatedAt": "2026-07-24T11:01:00Z",
            ]
            return Self.response(data: try JSONSerialization.data(withJSONObject: response))
        }
    }
}
