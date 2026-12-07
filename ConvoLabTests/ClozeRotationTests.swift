import XCTest
@testable import ConvoLab

final class ClozeRotationTests: XCTestCase {
    @MainActor
    func testOrderingMatchesServerAndAvoidsBoundaryRepeat() {
        let first = ClozeRotation.ordered(targetID: "target", cycle: 1, ids: ["a", "b", "c"], lastID: nil)
        XCTAssertEqual(first, ["b", "c", "a"])
        let boundary = ClozeRotation.ordered(targetID: "target", cycle: 1, ids: ["c", "a", "b"], lastID: first[0])
        XCTAssertNotEqual(boundary[0], first[0])
        XCTAssertEqual(Set(boundary), Set(first))
        XCTAssertEqual(ClozeRotation.ordered(targetID: "target", cycle: 2, ids: ["only"], lastID: "only"), ["only"])
    }
    @MainActor
    func testNextDiscardsRemovedContextsAndPinnedRelearningDoesNotConsumeRotation() {
        var snapshot = fixture(contextIDs: ["a", "b"], remaining: ["removed", "a", "b"])
        XCTAssertEqual(ClozeRotation.next(snapshot: &snapshot)?.id, "a")
        XCTAssertEqual(snapshot.rotation.remainingContextIds, ["b"])
        XCTAssertEqual(ClozeRotation.next(snapshot: &snapshot, repeating: "a")?.id, "a")
        XCTAssertEqual(snapshot.rotation.remainingContextIds, ["b"])
        XCTAssertEqual(ClozeRotation.next(snapshot: &snapshot)?.id, "b")
        XCTAssertEqual(ClozeRotation.next(snapshot: &snapshot)?.id, "a")
        var empty = fixture(contextIDs: [], remaining: ["removed"])
        XCTAssertNil(ClozeRotation.next(snapshot: &empty))
    }

    @MainActor
    private func fixture(contextIDs: [String], remaining: [String]) -> ClozePreparedSnapshot {
        let target = ClozeTarget(id: "target", label: "延期する", sense: "postpone", timeZone: "America/New_York",
                                 policy: .object([:]), policyVersion: 1, evidence: .object([:]), cards: [])
        let contexts = contextIDs.map { id in
            ClozePreparedSnapshot.Context(id: id, revision: 1, evidenceVersion: 1,
                                          bundle: .init(prompt: .object([:]), answer: .object([:])))
        }
        return ClozePreparedSnapshot(version: 1, target: target, productionCardId: "card",
                                     rotation: .init(cycle: 0, remainingContextIds: remaining), cards: [], contexts: contexts, exposures: [])
    }

}
