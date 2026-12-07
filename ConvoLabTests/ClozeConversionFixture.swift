import XCTest
@testable import ConvoLab

@MainActor
struct ClozeConversionFixture {
    let review: ClozeReviewFixture
    let session: ClozeConversionSession

    init() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
        api.setAccessToken("owner")
        review = try ClozeReviewFixture(client: api)
        session = try ClozeConversionSession(store: review.store, root: review.root.appending(path: "conversions"))
        session.choices = choices()
    }

    func card(id: String = "source", type: String = "cloze", text: String = "😀雨で{{c1::延期した}}。", revision: Int? = 0) -> StudyCard {
        .init(id: "legacy-\(id)", syncId: id, noteId: nil, revision: revision, cardType: type,
            prompt: .object(["clozeText": .string(text)]),
            answer: .object(["restoredTextReading": .string("😀雨[あめ]で延期[えんき]した。"),
                "sentenceEn": .string("It was postponed because of rain."),
                "answerAudio": .object(["id": .string("audio")])]),
            state: review.card.state, answerAudioSource: nil, createdAt: review.card.createdAt, updatedAt: review.card.updatedAt)
    }

    func choices() -> ClozeConversionChoices {
        .init(cards: [card(), card(id: "recognition", type: "recognition")], anchorID: "source",
            label: "延期する", reading: "えんきする", sense: "postpone", timeZone: "UTC", confirmed: true)
    }

    func planData(_ pending: ClozePendingConversion, applied: Bool = false) throws -> Data {
        let definition = try JSONSerialization.jsonObject(with: JSONEncoder().encode(pending.definition))
        return try JSONSerialization.data(withJSONObject: ["plan": [
            "id": pending.id, "definition": definition, "cards": [],
            "appliedAt": applied ? "2026-12-01T00:00:00.000Z" : NSNull()
        ]])
    }

    func preview() async throws -> ClozePendingConversion {
        MockURLProtocol.handler = { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any])
            let plan: [String: Any] = ["id": request.url!.lastPathComponent, "definition": body["definition"]!, "cards": [], "appliedAt": NSNull()]
            return Self.response(request, data: try JSONSerialization.data(withJSONObject: ["plan": plan]))
        }
        await session.start()
        XCTAssertNil(session.error)
        return try XCTUnwrap(session.pending)
    }

    nonisolated static func response(_ request: URLRequest, status: Int = 200, data: Data) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, data)
    }
}
