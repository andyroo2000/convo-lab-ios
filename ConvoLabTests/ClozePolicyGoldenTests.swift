import XCTest
@testable import ConvoLab

final class ClozePolicyGoldenTests: XCTestCase {
    private struct Fixture: Decodable { let cases: [Scenario]; let runCases: [RunScenario] }
    private struct RunScenario: Decodable {
        let name: String
        let events: [RunEvent]
        let expected: ExpectedRun
    }
    private struct ExpectedRun: Decodable { let dayCount: Int; let hasSuccess: Bool; let hasListeningGap: Bool }
    private struct RunEvent: Decodable {
        let at: String
        let rating: String
        let previous: String?
        let kind: ClozeOfflineEvent.Kind
        let sameDayRelearning: Bool
    }
    private struct Scenario: Decodable {
        let name: String
        let role: String
        let expected: String?
        let policy: JSONValue
        let evidence: [String: Bool]
        let introduced: Bool
        let activated: Bool
        let productionActive: Bool
        let keep: Bool
        let mastery: String
    }

    @MainActor
    func testSharedPolicyReasonsMatchBackend() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cloze-policy-v1", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        for scenario in fixture.cases {
            var recognition = ClozeRecognitionRun()
            recognition.hasSuccess = scenario.evidence["recognitionSuccess"] == true
            let state = ClozePolicyProgress(productionSuccess: scenario.evidence["productionSuccess"] == true,
                meaningRetirementEarned: scenario.evidence["meaningRetirementEarned"] == true,
                audioRetirementEarned: scenario.evidence["audioRetirementEarned"] == true,
                activatedAt: scenario.activated ? .now : nil, recognitionRun: recognition, audioRun: .init())
            let member = ClozePolicyProjection.Card(role: scenario.role, introduced: scenario.introduced, keep: scenario.keep)
            let environment = ClozePolicyProjection.Environment(productionActive: scenario.productionActive,
                recognitionMastery: try XCTUnwrap(StudyMasteryLevel(rawValue: scenario.mastery)))
            let actual = ClozePolicyProjection.reason(card: member, policy: try ClozeLearningPolicy.decode(scenario.policy),
                state: state, environment: environment)
            XCTAssertEqual(actual, scenario.expected, scenario.name)
        }
    }
    @MainActor
    func testSharedRecognitionContinuationsMatchBackend() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cloze-policy-v1", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        for scenario in fixture.runCases {
            var run = ClozeRecognitionRun()
            for input in scenario.events {
                let at = try XCTUnwrap(ISO8601Milliseconds.date(from: input.at))
                let event = ClozeOfflineEvent(id: "event", attemptId: "attempt", cardId: "card", contextId: nil, contextRevision: nil,
                    kind: input.kind, shownAt: at, revealedAt: at, reviewedAt: at, rating: input.rating, timeZone: "UTC")
                run.accept(event, sameDayRelearning: input.sameDayRelearning,
                    previousExposure: input.previous.flatMap(ISO8601Milliseconds.date))
            }
            XCTAssertEqual(run.dayCount, scenario.expected.dayCount, scenario.name)
            XCTAssertEqual(run.hasSuccess, scenario.expected.hasSuccess, scenario.name)
            XCTAssertEqual(run.hasListeningGap, scenario.expected.hasListeningGap, scenario.name)
        }
    }

}
