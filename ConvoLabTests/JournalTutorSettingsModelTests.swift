import Foundation
import XCTest
@testable import ConvoLab

@MainActor
final class JournalTutorSettingsModelTests: XCTestCase {
    private var model: JournalTutorSettingsModel!
    private var api: APIClient!

    override func setUp() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        api = APIClient(baseURL: URL(string: "https://journal.test")!, session: URLSession(configuration: config))
        api.setAccessToken("journal-test")
        model = JournalTutorSettingsModel(service: JournalService(api: api))
        MockURLProtocol.deferredHandler = nil
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/api/journal/tutor")
            return try Self.response("hana", nil)
        }
        await model.load()
    }

    override func tearDown() async throws {
        MockURLProtocol.handler = nil
        MockURLProtocol.deferredHandler = nil
    }

    func testMissingLevelDefaultsToBalancedAndReselectingDoesNotWrite() {
        XCTAssertEqual(model.preferences?.summary, "Hana · Balanced")
        model.select(.feedback(.balanced))
        model.select(.tutor("hana"))
        XCTAssertNil(model.saving)
    }

    func testFailedLoadCanRetryWithoutWritingDefault() async {
        let fresh = JournalTutorSettingsModel(service: JournalService(api: api))
        MockURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        await fresh.load()
        XCTAssertNotNil(fresh.errorMessage)
        XCTAssertNil(fresh.preferences)
        MockURLProtocol.handler = { _ in try Self.response(nil, .thorough) }
        await fresh.load()
        XCTAssertNil(fresh.errorMessage)
        XCTAssertEqual(fresh.preferences?.summary, "Thorough")
    }

    func testChangingFeedbackPreservesTutorAndDoesNotRefreshExistingQuestions() async {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(try Self.input(request), ["feedbackLevel": "gentle"])
            return try Self.response("hana", .gentle)
        }
        model.select(.feedback(.gentle))
        await model.saving?.value
        XCTAssertEqual(model.preferences?.summary, "Hana · Gentle")
        XCTAssertEqual(model.tutorRevision, 0)
        XCTAssertNil(model.errorMessage)
    }

    func testRapidTapsKeepLatestChoiceForEachFieldAndSerializeWrites() async throws {
        let deferred = LockedDeferredResponse()
        MockURLProtocol.deferredHandler = { request, completion in
            XCTAssertEqual(try? Self.input(request), ["tutorId": "ren"])
            deferred.hold(completion)
        }
        model.select(.tutor("ren"))
        await deferred.waitUntilPending()
        model.select(.feedback(.gentle))
        model.select(.feedback(.thorough))
        model.select(.tutor("hana"))
        XCTAssertEqual(model.preferences?.summary, "Hana · Thorough")
        XCTAssertEqual(model.tutorRevision, 0)
        MockURLProtocol.deferredHandler = nil
        MockURLProtocol.handler = { request in
            let input = try Self.input(request)
            if input == ["tutorId": "hana"] { return try Self.response("hana", .thorough) }
            XCTAssertEqual(input, ["feedbackLevel": "thorough"])
            return try Self.response("ren", .thorough)
        }
        deferred.succeed(with: try Self.response("ren", .balanced))
        await model.saving?.value
        XCTAssertEqual(model.preferences?.summary, "Hana · Thorough")
        XCTAssertEqual(model.tutorRevision, 2)
        XCTAssertNil(model.errorMessage)
    }

    func testRejectedWriteRollsBackAndAllowsRetry() async {
        MockURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        model.select(.feedback(.thorough))
        XCTAssertEqual(model.preferences?.feedbackLevel, .thorough)
        await model.saving?.value
        XCTAssertEqual(model.preferences?.feedbackLevel, .balanced)
        XCTAssertNotNil(model.errorMessage)
        MockURLProtocol.handler = { _ in try Self.response("hana", .thorough) }
        model.select(.feedback(.thorough))
        await model.saving?.value
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.preferences?.feedbackLevel, .thorough)
    }

    func testUnconfirmedLevelDoesNotCancelQueuedTutorChange() async {
        MockURLProtocol.handler = { request in
            if try Self.input(request) == ["tutorId": "ren"] { return try Self.response("ren", .balanced) }
            return try Self.response("hana", nil)
        }
        model.select(.feedback(.gentle))
        model.select(.tutor("ren"))
        await model.saving?.value
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.preferences?.summary, "Ren · Balanced")
        XCTAssertEqual(model.tutorRevision, 1)
    }

    func testAccountSwitchDiscardsLateResponseAndBlocksPendingRequests() async throws {
        let deferred = LockedDeferredResponse()
        MockURLProtocol.deferredHandler = { _, completion in deferred.hold(completion) }
        model.select(.feedback(.thorough))
        await deferred.waitUntilPending()
        model.select(.tutor("ren"))
        api.setAccessToken("changed-account")
        MockURLProtocol.deferredHandler = nil
        deferred.succeed(with: try Self.response("hana", .thorough))
        await model.saving?.value
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.preferences?.summary, "Hana · Balanced")
        XCTAssertEqual(model.tutorRevision, 0)
    }

    nonisolated private static func input(_ request: URLRequest) throws -> [String: String] {
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/api/journal/tutor")
        return try JSONDecoder().decode([String: String].self, from: requestBody(request))
    }

    nonisolated private static func response(_ id: String?, _ level: JournalFeedbackLevel?) throws -> (HTTPURLResponse, Data) {
        var preferences: [String: Any] = ["tutors": [
            ["id": "hana", "name": "Hana", "gender": "F", "avatar": "hana-v1"],
            ["id": "ren", "name": "Ren", "gender": "M", "avatar": "ren-v1"]
        ]]
        preferences["selectedId"] = id
        preferences["feedbackLevel"] = level?.rawValue
        let url = URL(string: "https://journal.test/api/journal/tutor")!
        return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                try JSONSerialization.data(withJSONObject: ["data": preferences]))
    }
}
