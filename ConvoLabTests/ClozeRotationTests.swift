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
}
