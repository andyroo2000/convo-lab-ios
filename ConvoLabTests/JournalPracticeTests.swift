import Foundation
import XCTest
@testable import ConvoLab

@MainActor
final class JournalPracticeTests: XCTestCase {
    private var directory: URL!
    private let entryID = "01arz3ndektsv4rrffq69g5fav"
    private let analysisID = "01arz3ndektsv4rrffq69g5faw"
    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    func testExactPendingAnswerSurvivesReopening() throws {
        let storage = PracticeStorage(directory: directory, entryID: entryID, analysisID: analysisID)
        let request = PracticeRequest(requestId: UUID().uuidString, expectedVersion: 4, action: "answer", text: "  映画はおもしろかったです。\n")
        try storage.write(PracticeDraft(sessionID: entryID, pending: request, replies: ["answer": request.text!]))
        let reopened = try storage.read()
        XCTAssertEqual(reopened.pending?.requestId, request.requestId)
        XCTAssertEqual(reopened.pending?.text, request.text)
        XCTAssertEqual(reopened.replies["answer"], request.text)
    }

    func testDeletedAccountDirectoryCannotBeRecreatedByLateSave() throws {
        let storage = PracticeStorage(directory: directory, entryID: entryID, analysisID: analysisID)
        try FileManager.default.removeItem(at: directory)
        XCTAssertThrowsError(try storage.write(PracticeDraft()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testCorruptDraftIsPreservedBeforeReplacement() throws {
        let storage = PracticeStorage(directory: directory, entryID: entryID, analysisID: analysisID)
        try storage.write(PracticeDraft())
        let original = Data("unfinished damaged reply".utf8)
        try original.write(to: storage.file)
        XCTAssertThrowsError(try storage.read())
        try storage.write(PracticeDraft(replies: ["new": "新しい答え"]))
        let files = try FileManager.default.contentsOfDirectory(at: storage.file.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(files.first { $0.lastPathComponent.contains("recovery-") })
        XCTAssertEqual(try Data(contentsOf: backup), original)
    }

    func testClarificationTurnDoesNotChangeTheAnswerDraftKey() async throws {
        let api = APIClient(baseURL: URL(string: "https://journal.test")!)
        api.setAccessToken("test-token")
        let store = JournalStore(api: api, userID: 1, storageRoot: directory)
        let entry = JournalEntryModel(id: entryID, store: store)
        let analysis = JournalAnalysis(id: analysisID, sourceVersion: 1, status: .ready, result: nil, error: nil, updatedAt: "")
        let model = PracticeModel(entry: entry, analysis: analysis)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.storage.directory.path))
        await model.restore()
        XCTAssertNil(model.error)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.storage.directory.path))
        model.session = session(turns: [turn("question", kind: "question")])
        model.reply = "途中の答え"
        let saved = await model.flush()
        XCTAssertTrue(saved)
        model.asking = true
        model.reply = "もう少し説明してください。"
        model.session = session(turns: [turn("question", kind: "question"), turn("clarify", kind: "message")])
        model.asking = false
        XCTAssertEqual(model.reply, "途中の答え")
        model.session = session(turns: [turn("new-question", kind: "question")])
        XCTAssertEqual(model.reply, "")
    }

    private func turn(_ id: String, kind: String) -> PracticeTurn {
        PracticeTurn(id: id, role: "tutor", kind: kind, text: "Try this.", blocks: [], segments: [])
    }
    private func session(turns: [PracticeTurn]) -> PracticeSession {
        PracticeSession(id: entryID, entryId: entryID, analysisId: analysisID, replyRevision: 0, version: 4, busy: false, error: nil, pendingText: nil,
                        state: PracticeState(phase: "exercise", topics: [], topicsReady: true, topicIds: [], topicIndex: 0, lesson: nil, turns: turns))
    }
}
