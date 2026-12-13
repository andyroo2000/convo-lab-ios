import Foundation

nonisolated struct JournalTutor: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let gender: String
    let avatar: String
    var avatarUrl: String? = nil
}

nonisolated enum JournalFeedbackLevel: String, Codable, CaseIterable, Sendable {
    case gentle, balanced, thorough
}

nonisolated struct JournalTutorPreferences: Codable, Sendable {
    var selectedId: String?
    let tutors: [JournalTutor]
    var feedbackLevel: JournalFeedbackLevel

    init(selectedId: String?, tutors: [JournalTutor], feedbackLevel: JournalFeedbackLevel = .balanced) {
        self.selectedId = selectedId
        self.tutors = tutors
        self.feedbackLevel = feedbackLevel
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        selectedId = try values.decodeIfPresent(String.self, forKey: .selectedId)
        tutors = try values.decode([JournalTutor].self, forKey: .tutors)
        feedbackLevel = try values.decodeIfPresent(JournalFeedbackLevel.self, forKey: .feedbackLevel) ?? .balanced
    }

    var summary: String {
        let name = tutors.first { $0.id == selectedId }?.name
        return [name, feedbackLevel.rawValue.capitalized].compactMap { $0 }.joined(separator: " · ")
    }
}
nonisolated struct JournalTutorChoice: Encodable, Sendable { let tutorId: String }
nonisolated struct JournalFeedbackChoice: Encodable, Sendable { let feedbackLevel: JournalFeedbackLevel }
nonisolated struct JournalQuestionInput: Encodable, Sendable {
    let analysisId: String
    let replyId: String?
}
nonisolated struct JournalTutorQuestion: Codable, Identifiable, Sendable {
    let id: String
    let text: String
    let reading: String
    let translation: String
    let tutor: JournalTutor?
    var audio: JournalQuestionAudioState? = nil
}

nonisolated struct JournalQuestionAudioState: Codable, Sendable {
    let status: String
    let error: String?
    var waiting: Bool { status == "queued" || status == "processing" }
}
