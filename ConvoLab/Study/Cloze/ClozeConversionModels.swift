import Foundation

enum ClozeConversionRole: String, nonisolated Codable, CaseIterable, Sendable {
    case comprehension, audio, meaning, reading
    var title: String {
        switch self {
        case .comprehension: "Comprehension — keep independent"
        case .audio: "Listening recognition"
        case .meaning: "Meaning recognition"
        case .reading: "Targeted reading — keep independent"
        }
    }
}

struct ClozeConversionDefinition: nonisolated Codable, Equatable, Sendable {
    struct Context: nonisolated Codable, Equatable, Identifiable, Sendable {
        let id: String
        let content: ClozeContextContent
        let sourceCardId: String
        let sourceRevision: Int
    }
    let targetId: String
    let productionCardId: String
    let recognitionCardIds: [String]
    let retireProductionCardIds: [String]
    let label: String
    let reading: String
    let sense: String
    let timeZone: String
    let roles: [String: ClozeConversionRole]
    let contexts: [Context]
}

struct ClozeConversionPlan: nonisolated Decodable, Sendable {
    struct Card: nonisolated Decodable, Identifiable, Sendable {
        let id: String
        let cardType: String
        let studyStatus: String
        let dueAt: Date?
        let lastReviewedAt: Date?
    }
    let id: String
    let appliedAt: Date?
    let targetId: String?
    let definition: ClozeConversionDefinition
    let cards: [Card]
}

struct ClozeConversionPreviewInput: nonisolated Encodable, Sendable {
    let definition: ClozeConversionDefinition
    let sameSenseConfirmed = true
}
struct ClozeConversionReceipt: nonisolated Codable, Equatable, Sendable {
    let previewId: String
    let previewedAt: String
}
struct ClozePendingConversion: nonisolated Codable, Equatable, Identifiable, Sendable {
    let id: String
    let definition: ClozeConversionDefinition
    let sourceCards: [StudyCard]
    var receipt: ClozeConversionReceipt?
    var rejected = false
}
struct ClozeConversionPlanResponse: nonisolated Decodable, Sendable { let plan: ClozeConversionPlan }
struct ClozeConversionApplyResponse: nonisolated Decodable, Sendable {
    let plan: ClozeConversionPlan
    let target: ClozeTarget
}
struct ClozeConversionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
