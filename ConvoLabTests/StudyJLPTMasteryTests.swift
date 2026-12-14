import SwiftUI
import XCTest
@testable import ConvoLab

@MainActor
final class StudyJLPTMasteryTests: XCTestCase {
    func testAllFiveLevelsDecodeAndSurviveCachedOverviewRoundTrip() throws {
        let metric: [String: Int] = ["masteryPercent": 12, "known": 10, "matched": 20, "covered": 20, "total": 130]
        var vocabulary = metric
        vocabulary["tested"] = 13
        vocabulary["contextOnly"] = 7
        let band = ["vocabulary": vocabulary, "grammar": metric]
        let levels = Dictionary(uniqueKeysWithValues: ["N5", "N4", "N3", "N2", "N1"].map { ($0, band) })
        let payload: [String: Any] = ["dueCount": 0, "newCount": 0, "reviewCount": 0, "newCardsPerDay": 20, "jlptMastery": levels]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let overview = try JSONDecoder().decode(StudyOverview.self, from: data)
        let mastery = try XCTUnwrap(overview.jlptMastery)
        XCTAssertEqual(mastery.n3?.vocabulary.known, 10)
        XCTAssertEqual(mastery.n3?.vocabulary.matchBreakdown?.tested, 13)
        XCTAssertEqual(mastery.n3?.vocabulary.matchBreakdown?.contextOnly, 7)
        XCTAssertNil(mastery.n3?.grammar.matchBreakdown)
        XCTAssertEqual(mastery.n2?.grammar.total, 130)
        XCTAssertEqual(mastery.n1?.grammar.masteryPercent, 12)
        let restored = try JSONDecoder().decode(StudyOverview.self, from: JSONEncoder().encode(overview))
        XCTAssertEqual(restored.jlptMastery, mastery)
    }

    func testLegacyN5OnlyPayloadLeavesHigherLevelsAbsent() throws {
        let data = Data(#"{"N5":{"vocabulary":{"masteryPercent":0,"covered":0,"total":684},"grammar":{"masteryPercent":0,"covered":0,"total":77}}}"#.utf8)
        let mastery = try JSONDecoder().decode(StudyJLPTMastery.self, from: data)
        XCTAssertEqual(mastery.n5.vocabulary.total, 684)
        XCTAssertNil(mastery.n5.vocabulary.matchBreakdown)
        XCTAssertNil(mastery.n4)
        XCTAssertNil(mastery.n3)
        XCTAssertNil(mastery.n2)
        XCTAssertNil(mastery.n1)
    }

    func testVocabularyAnnouncesTestedAndContextOnlyMatchesSeparatelyFromKnown() {
        let metric = StudyJLPTMasteryMetric(
            masteryPercent: 50, known: 5, knownFromCards: 3, knownFromWaniKani: 4, knownFromBoth: 2,
            matched: 8, tested: 3, contextOnly: 5, covered: 8, total: 10
        )
        let row = JLPTMasteryMetricRow(
            level: "N3", title: "Vocabulary", metric: metric, tint: .green, showSourceBreakdown: true
        )
        XCTAssertEqual(
            row.accessibilitySummary,
            "50 percent, 5 of 10 known at Guru or above, 3 from ConvoLab cards, 4 from WaniKani, 2 counted in both, 8 of 10 matched in your cards, 3 directly tested, 5 in sentences only"
        )
        let grammar = JLPTMasteryMetricRow(level: "N3", title: "Grammar", metric: metric, tint: .green)
        XCTAssertEqual(grammar.accessibilitySummary, "50 percent, 5 of 10 known at Guru or above, 8 of 10 matched in your cards")
    }

    func testPartialOrInconsistentCountsDoNotMislabelMatches() {
        for contextOnly in [nil, -1, 2, 4] as [Int?] {
            let metric = StudyJLPTMasteryMetric(
                masteryPercent: 0, matched: 3, tested: 0, contextOnly: contextOnly, covered: 3, total: 10
            )
            let row = JLPTMasteryMetricRow(
                level: "N3", title: "Vocabulary", metric: metric, tint: .green, showSourceBreakdown: true
            )
            XCTAssertEqual(row.accessibilitySummary, "0 percent, 3 of 10 matched in your cards")
        }
    }

    func testZeroTestedIsDistinctFromMissingData() {
        let metric = StudyJLPTMasteryMetric(
            masteryPercent: 0, matched: 3, tested: 0, contextOnly: 3, covered: 3, total: 10
        )
        let row = JLPTMasteryMetricRow(
            level: "N3", title: "Vocabulary", metric: metric, tint: .green, showSourceBreakdown: true
        )
        XCTAssertEqual(row.accessibilitySummary, "0 percent, 3 of 10 matched in your cards, 0 directly tested, 3 in sentences only")
    }

    func testOnlyVocabularyRendersAdditionalMatchRows() throws {
        let legacy = StudyJLPTMasteryMetric(masteryPercent: 20, known: 2, matched: 8, covered: 8, total: 10)
        let current = StudyJLPTMasteryMetric(
            masteryPercent: 20, known: 2, matched: 8, tested: 3, contextOnly: 5, covered: 8, total: 10
        )
        func render(vocabulary: StudyJLPTMasteryMetric, grammar: StudyJLPTMasteryMetric) throws -> UIImage {
            let band = JLPTMasteryLevelBand(
                level: "N3", caption: "Intermediate", mastery: .init(vocabulary: vocabulary, grammar: grammar)
            )
            return try XCTUnwrap(ImageRenderer(content: band.frame(width: 320).padding().background(StudyTimePaper.paper)).uiImage)
        }
        let original = try render(vocabulary: legacy, grammar: legacy)
        let updated = try render(vocabulary: current, grammar: legacy)
        let both = try render(vocabulary: current, grammar: current)
        XCTAssertGreaterThan(updated.size.height, original.size.height)
        XCTAssertEqual(updated.size.height, both.size.height)
        let snapshot = XCTAttachment(image: updated)
        snapshot.name = "JLPT vocabulary matches"
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }
}
