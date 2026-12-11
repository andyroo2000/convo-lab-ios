#if DEBUG
import Foundation

/// Intercepts practice traffic only inside the isolated navigation UI-test app.
nonisolated final class JournalPracticeNavigationFixture: @unchecked Sendable {
    static let shared = JournalPracticeNavigationFixture()
    private let lock = NSLock()
    private var phase = "topics"
    private var version = 1
    private var turns: [PracticeTurn] = []

    @MainActor static func seedLegacyAnswer(userID: Int) {
        guard ProcessInfo.processInfo.arguments.contains("-journal-saved-answer-fixture") else { return }
        let directory = JournalDraftStorage(userID: userID).directory
        let storage = try! JournalAnswerStorage(directory: directory, entryID: PracticeFixtureContent.entryID, analysisID: PracticeFixtureContent.analysisID)
        try! storage.save(JournalAnswerDraft(answer: "Saved unfinished reply"))
    }

    func response(path: String, body: String) -> String? {
        guard path.hasSuffix("/practice") || path.hasPrefix("/api/journal/practice/") else { return nil }
        lock.lock(); defer { lock.unlock() }
        if path.hasSuffix("/turn"), let request = try? JSONDecoder().decode(PracticeRequest.self, from: Data(body.utf8)) {
            advance(request)
        }
        let state = PracticeState(phase: phase, topics: PracticeFixtureContent.topics, topicsReady: true,
            topicIds: phase == "topics" ? [] : ["past"], topicIndex: 0, lesson: phase == "topics" ? nil : PracticeFixtureContent.lesson, turns: turns)
        let session = PracticeSession(id: PracticeFixtureContent.sessionID, entryId: PracticeFixtureContent.entryID,
            analysisId: PracticeFixtureContent.analysisID, replyRevision: 0, version: version, busy: false, error: nil, pendingText: nil, state: state)
        return String(decoding: try! JSONEncoder().encode(JournalResource(data: session)), as: UTF8.self)
    }

    private func advance(_ request: PracticeRequest) {
        version += 1
        switch request.action {
        case "select": phase = "explanation"
        case "ready", "another": phase = "exercise"; turns = [PracticeFixtureContent.question]
        case "answer":
            answer(request)
        case "message": turns.append(PracticeFixtureContent.clarification)
        case "next", "finish": phase = "complete"
        case "restart": phase = "topics"; turns = []
        default: break
        }
    }
    private func answer(_ request: PracticeRequest) {
        turns.append(PracticeTurn(id: request.requestId, role: "learner", kind: "answer", text: request.text ?? "", blocks: [], segments: []))
        let exact = request.text == "おもしろかったです"
        if exact || request.text == "おもしろかった" {
            turns.append(PracticeTurn(id: request.requestId + "-receipt", role: "tutor", kind: "correct",
                text: "正解[せいかい]！", blocks: [], segments: [], reinforcement: exact ? "かったです marks the polite past." : nil))
            turns.append(PracticeTurn(id: request.requestId + "-next", role: "tutor", kind: "question", text: "Describe yesterday’s dinner.", blocks: [], segments: []))
        } else {
            phase = "feedback"
            turns.append(PracticeFixtureContent.feedback)
        }
    }

}
#endif
