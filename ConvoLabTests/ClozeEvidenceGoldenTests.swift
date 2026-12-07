import CryptoKit
import XCTest
@testable import ConvoLab

final class ClozeEvidenceGoldenTests: XCTestCase {
    private struct Fixture: Decodable {
        let sameDayCases: [SameDay]
        let runCases: [Run]
    }
    private struct SameDay: Decodable {
        let name: String
        let queueState: String
        let lastReviewedAt: Date?
        let shownAt: Date
        let timeZone: String
        let expected: Bool
    }
    private struct Run: Decodable {
        let name: String
        let events: [Event]
        let expected: JSONValue
    }
    private struct Event: Decodable {
        let contextId: String
        let rating: String
        let sameDayRelearning: Bool
        let kind: ClozeOfflineEvent.Kind
        let shownAt: Date
        let reviewedAt: Date
        let timeZone: String

        var event: ClozeOfflineEvent {
            .init(id: "receipt", attemptId: "attempt", cardId: "card", contextId: contextId, contextRevision: 1,
                  kind: kind, shownAt: shownAt, revealedAt: reviewedAt, reviewedAt: reviewedAt, rating: rating, timeZone: timeZone)
        }
    }

    @MainActor
    func testCanonicalEvidenceFixtureIdentity() throws {
        let hash = SHA256.hash(data: try fixtureData()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hash, "f732baeba037d6652a8184cd40bef424ccd2c179216367645630f5a4606f291e")
    }

    @MainActor
    func testSameDayEvidenceMatchesPHPIncludingLegacyCardsWithoutRotatedContext() throws {
        let fixture = try StorageCodec.decoder.decode(Fixture.self, from: fixtureData())
        for item in fixture.sameDayCases {
            let card = StudyCard(id: "card", noteId: nil, cardType: "cloze", prompt: .null, answer: .null,
                state: .init(dueAt: nil, introducedAt: nil, failedAt: nil, queueState: item.queueState,
                             scheduler: nil, source: .null), answerAudioSource: nil, createdAt: .distantPast, updatedAt: .distantPast)
            var progress = try progress(card: card)
            if let last = item.lastReviewedAt { progress.lastReviews["card"] = .init(at: last, contextID: nil) }
            XCTAssertEqual(progress.sameDayRelearning(card: card, at: item.shownAt, timeZone: item.timeZone), item.expected, item.name)
            // Evidence exclusion does not require an existing rotating context.
            XCTAssertNil(progress.repeatingContext(card: card, at: item.shownAt, timeZone: item.timeZone))
        }
    }

    @MainActor
    func testProductionRunsMatchPHPAcrossRetriesLapsesAndMidnight() throws {
        let fixture = try StorageCodec.decoder.decode(Fixture.self, from: fixtureData())
        for item in fixture.runCases {
            var run = ClozeProductionRun()
            for event in item.events { run.accept(event.event, sameDayRelearning: event.sameDayRelearning) }
            let expected = try StorageCodec.decoder.decode(ClozeProductionRun.self, from: StorageCodec.encoder.encode(item.expected))
            XCTAssertEqual(run, expected, item.name)
            XCTAssertEqual(item.expected["diverse"], .bool(run.diverse), item.name)
            XCTAssertEqual(item.expected["ready"], .bool(run.ready), item.name)
        }
    }

    @MainActor
    private func progress(card: StudyCard) throws -> ClozeLocalProgress {
        let evidence = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(ClozeProductionRun()))
        let target = ClozeTarget(id: "target", label: "word", sense: "sense", timeZone: "UTC", policy: .null,
            policyVersion: 1, evidence: .object(["productionRun": evidence]), cards: [])
        let lease = ClozePreparedLease(id: "lease", issuedAt: .distantPast, expiresAt: .distantFuture,
            snapshot: .init(version: 1, target: target, productionCardId: "card",
                rotation: .init(cycle: 0, remainingContextIds: nil, lastContextId: nil),
                cards: [.init(id: "card", card: card, schedule: .null, contentRevision: 1)], contexts: [], exposures: []))
        return try ClozeLocalProgress(lease: lease)
    }

    @MainActor
    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cloze-evidence-v1", withExtension: "json"))
        return try Data(contentsOf: url)
    }
}
