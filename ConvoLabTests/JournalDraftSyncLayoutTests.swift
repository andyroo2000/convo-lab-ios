import SwiftUI
import XCTest
@testable import ConvoLab

@MainActor
final class JournalDraftSyncLayoutTests: XCTestCase {
    func testStatusChangesPreserveHeightAtStandardAndAccessibilitySizes() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let heights = [nil, "Not saved on this device", "Saved on this device", "Syncing…", "Synced"].map { status in
                let view = JournalDraftSyncStatus(status: status).environment(\.dynamicTypeSize, size)
                return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 180, height: 500)).height
            }
            XCTAssertGreaterThan(heights[0], 0)
            XCTAssertEqual(Set(heights).count, 1)
        }
    }
}
