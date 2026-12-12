#if DEBUG
import Foundation

/// Intercepts practice traffic only inside the isolated navigation UI-test app.
nonisolated final class JournalPracticeNavigationFixture: @unchecked Sendable {
    static let shared = JournalPracticeNavigationFixture()
    private let lock = NSLock()
    private var phase = "topics"
    private var version = 1
    private var turns: [PracticeTurn] = []
    private var selected: [String] = []
    private var topicIndex = 0
    private var pendingPolls = 0

    private init() {
        guard ProcessInfo.processInfo.arguments.contains("-journal-practice-history") else { return }
        selected = ["past"]
        phase = "exercise"
        turns = PracticeFixtureContent.history()
    }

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
        } else if pendingPolls > 0 {
            pendingPolls -= 1
            if pendingPolls == 0 { phase = "explanation"; version += 1 }
        }
        let lesson = selected.indices.contains(topicIndex) && pendingPolls == 0 ? PracticeFixtureContent.lesson(for: selected[topicIndex]) : nil
        let state = PracticeState(phase: phase, topics: PracticeFixtureContent.topics, topicsReady: true,
            topicIds: selected, topicIndex: topicIndex, lesson: lesson, turns: turns)
        let session = PracticeSession(id: PracticeFixtureContent.sessionID, entryId: PracticeFixtureContent.entryID,
            analysisId: PracticeFixtureContent.analysisID, replyRevision: 0, version: version, busy: pendingPolls > 0, error: nil, pendingText: nil, state: state)
        return String(decoding: try! JSONEncoder().encode(JournalResource(data: session)), as: UTF8.self)
    }

    private func advance(_ request: PracticeRequest) {
        version += 1
        switch request.action {
        case "select":
            selected = request.topicIds ?? []
            // Return a busy session through one poll, without blocking URLProtocol or sleeping.
            pendingPolls = 2
        case "ready", "another": phase = "exercise"; turns = [PracticeFixtureContent.question]
        case "answer":
            answer(request)
        case "message": turns.append(PracticeFixtureContent.clarification)
        case "next" where selected.indices.contains(topicIndex + 1):
            topicIndex += 1
            turns = []
            pendingPolls = 2
        case "next", "finish": phase = "complete"
        case "restart": phase = "topics"; turns = []; selected = []; topicIndex = 0
        default: break
        }
    }
    private func answer(_ request: PracticeRequest) {
        turns.append(PracticeTurn(id: request.requestId, role: "learner", kind: "answer", text: request.text ?? "", blocks: [], segments: []))
        let exact = request.text == "おもしろかったです"
        if exact || request.text == "おもしろかった" {
            turns.append(PracticeTurn(id: request.requestId + "-tutor", role: "tutor", kind: "correct",
                text: "正解[せいかい]！", blocks: [], segments: [], reinforcement: exact ? "かったです marks the polite past." : nil))
            turns.append(PracticeTurn(id: request.requestId + "-next", role: "tutor", kind: "question", text: "Describe yesterday’s dinner.", blocks: [], segments: []))
        } else {
            phase = "feedback"
            turns.append(PracticeFixtureContent.feedback)
        }
    }

}
#endif
