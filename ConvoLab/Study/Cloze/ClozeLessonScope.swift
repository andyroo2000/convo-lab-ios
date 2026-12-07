import Foundation

struct ClozeLessonScope: nonisolated Codable, Equatable, Sendable {
    let pileId: String?
    let cohortId: String?

    nonisolated init(pileID: String? = nil, cohortID: String? = nil) {
        // Cohort selection takes precedence in the shared lesson loader as well.
        pileId = cohortID == nil ? pileID : nil
        cohortId = cohortID
    }
}

struct ClozeIntroductionInput: nonisolated Encodable, Sendable {
    let cardId: String
    let scope: ClozeLessonScope?
}
