import Foundation
import SwiftData
@testable import ConvoLab

@MainActor
struct ClozeReviewFixture {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let container: ModelContainer
    let store: StudyStore
    let lease: ClozePreparedLease
    var card: StudyCard { lease.snapshot.cards[0].card }

    init(practiceOnly: Bool = false, client: APIClient? = nil) throws {
        container = try Persistence.makeContainer(inMemory: true)
        let api = client ?? APIClient(baseURL: URL(string: "https://example.test")!)
        store = StudyStore(initialUserID: 1, api: api, context: container.mainContext,
            mediaCache: MediaCache(initialUserID: 1, api: api, context: container.mainContext), clozeStorageRoot: root)
        lease = try Self.lease(practiceOnly: practiceOnly)
        try store.clozeStudy.outbox.cache(lease)
        store.cards = [card]
        store.libraryCards = [card]
        try store.upsertLocalCard(card, markedDirty: false)
        try container.mainContext.save()
    }

    private static func lease(practiceOnly: Bool) throws -> ClozePreparedLease {
        let at = ISO8601Milliseconds.canonicalDate(Date.now.addingTimeInterval(-60))
        let card = StudyCard(id: "card", noteId: nil, cardType: "cloze",
            prompt: .object(["clozeText": .string("古い{{c1::例}}。")]), answer: .object([:]),
            state: .init(dueAt: at, introducedAt: at.addingTimeInterval(-86400), failedAt: nil,
                queueState: "review", scheduler: nil, source: .null), answerAudioSource: nil,
            clozeTargetId: "target", requiredReviewCapability: "rotating_cloze_online_v1", createdAt: at, updatedAt: at)
        let run = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(ClozeProductionRun()))
        let target = ClozeTarget(id: "target", label: "延期する", sense: "postpone", timeZone: "America/New_York",
            policy: .object(["separationHours": .number(24)]), policyVersion: 1,
            evidence: .object(["productionRun": run]),
            cards: [.init(id: "card", kind: "production", dueAt: at, role: "production", policyReason: nil,
                availableAt: practiceOnly ? nil : at)])
        let contexts = ["a", "b"].map {
            ClozePreparedSnapshot.Context(id: $0, revision: 1, evidenceVersion: 1,
                bundle: .init(prompt: .object(["clozeText": .string("雨で{{c1::延期した}}。")]),
                    answer: .object(["expression": .string("雨で延期した。")])) )
        }
        return .init(id: "lease", issuedAt: at, expiresAt: at.addingTimeInterval(5 * 86400),
            snapshot: .init(version: 1, target: target, productionCardId: "card",
                rotation: .init(cycle: 1, remainingContextIds: ["a", "b"], lastContextId: nil),
                cards: [.init(id: "card", card: card, schedule: .object([:]), contentRevision: 1)], contexts: contexts, exposures: []))
    }
}
