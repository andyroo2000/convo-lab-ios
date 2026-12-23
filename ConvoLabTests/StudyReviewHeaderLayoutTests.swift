import SwiftUI
import XCTest
@testable import ConvoLab

@MainActor
final class StudyReviewHeaderLayoutTests: XCTestCase {
    private let counts = StudyQueueCountsView(failed: 10, remaining: 68)

    func testTwoDigitCountsFitBesideAllThreeReviewActionsOnPhone() {
        let size = measure(header(counts), width: 402)
        XCTAssertLessThanOrEqual(size.width, 402)
        XCTAssertEqual(size.height, 44 + 4, accuracy: 1)
    }

    func testNarrowHeaderMovesCountsBelowButtonsAsOneRow() {
        let size = measure(header(counts), width: 320)
        let row = measure(counts, width: 320)
        XCTAssertLessThanOrEqual(size.width, 320)
        XCTAssertEqual(size.height, 44 + 4 + row.height, accuracy: 1)
    }

    func testLargeCountsStayOnOneLineAtAccessibilitySizes() {
        let largeCounts = StudyQueueCountsView(failed: 123, remaining: 4567)
        for scale in [DynamicTypeSize.accessibility1, .accessibility5] {
            let size = measure(header(largeCounts), width: 320, scale: scale)
            let narrow = measure(largeCounts, width: 296, scale: scale)
            let wide = measure(largeCounts, width: 800, scale: scale)
            XCTAssertLessThanOrEqual(size.width, 320)
            XCTAssertLessThanOrEqual(narrow.width, 296)
            XCTAssertLessThanOrEqual(narrow.height, wide.height + 1)
            XCTAssertGreaterThanOrEqual(size.height, 44 + 4 + narrow.height)
        }
    }

    private func header(_ counts: StudyQueueCountsView) -> some View {
        VStack(spacing: 0) {
            StudyReviewHeader(progress: .init(completed: 0, total: 0), queueCounts: counts) {
                Text("End session")
                    .font(StudyWashiStyle.actionFont)
                    .fixedSize()
                    .padding(.horizontal, 13)
                    .padding(.vertical, 3)
                    .frame(minHeight: 44)
            } actions: {
                ForEach(["pencil", "ellipsis.circle", "speaker.wave.2.fill"], id: \.self) { symbol in
                    Image(systemName: symbol).frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }

    private func measure(_ view: some View, width: CGFloat, scale: DynamicTypeSize = .large) -> CGSize {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, scale))
        return host.sizeThatFits(in: CGSize(width: width, height: 600))
    }
}
