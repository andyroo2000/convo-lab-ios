import XCTest
@testable import ConvoLab

final class ClozeCardMetadataTests: XCTestCase {
    @MainActor
    func testRoutingMetadataSurvivesStorageAndCardProjections() throws {
        let original = card()
        let restored = try StorageCodec.decoder.decode(StudyCard.self, from: StorageCodec.encoder.encode(original))
        let renamed = restored.replacingIdentity(id: "local", syncId: "canonical")
        let scheduled = try renamed.applyingReview(.good, at: Date(timeIntervalSince1970: 1000))
        let suspended = try StudyCardActionProjection.prepare(action: .suspend, card: scheduled,
            mode: nil, dueAt: nil, timeZone: .gmt, now: Date(timeIntervalSince1970: 1001)).card
        let edited = StudyCardEditorProjection.updating(suspended, with: StudyCardDraft(card: suspended),
            at: Date(timeIntervalSince1970: 1002)).card
        let preserved = original.preservingSchedule(from: scheduled)
        XCTAssertEqual(preserved.state, scheduled.state)
        XCTAssertEqual(preserved.updatedAt, scheduled.updatedAt)
        for value in [restored, renamed, scheduled, suspended, edited, preserved, edited.replacingVariantStatus("available")] {
            XCTAssertEqual(value.clozeTargetId, "target")
            XCTAssertEqual(value.requiredReviewCapability, "rotating_cloze_v1")
            XCTAssertTrue(value.requiresClozeAttempt)
        }
    }

    @MainActor
    func testLegacyPayloadRemainsOrdinaryAndCapabilityOnlyPayloadFailsClosed() throws {
        let data = try StorageCodec.encoder.encode(card())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "clozeTargetId")
        let incomplete = try StorageCodec.decoder.decode(StudyCard.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(incomplete.requiresClozeAttempt)
        object.removeValue(forKey: "requiredReviewCapability")
        let legacy = try StorageCodec.decoder.decode(StudyCard.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(legacy.requiresClozeAttempt)
        let reconciled = legacy.resolvingProgressionMetadata(fallingBackTo: card())
        XCTAssertEqual(reconciled.clozeTargetId, "target")
        XCTAssertTrue(reconciled.requiresClozeAttempt)
        object["clozeTargetId"] = NSNull()
        object["requiredReviewCapability"] = NSNull()
        let cleared = try StorageCodec.decoder.decode(StudyCard.self, from: JSONSerialization.data(withJSONObject: object))
            .resolvingProgressionMetadata(fallingBackTo: card())
        XCTAssertNil(cleared.clozeTargetId)
        XCTAssertNil(cleared.requiredReviewCapability)
        XCTAssertFalse(cleared.requiresClozeAttempt)
    }

    @MainActor
    private func card() -> StudyCard {
        StudyCard(id: "card", noteId: nil, cardType: "cloze", prompt: .object([:]), answer: .object([:]),
            state: .init(dueAt: nil, introducedAt: nil, failedAt: nil, queueState: "new", scheduler: nil, source: .null),
            answerAudioSource: nil, clozeTargetId: "target", requiredReviewCapability: "rotating_cloze_v1",
            createdAt: .distantPast, updatedAt: .distantPast)
    }
}
