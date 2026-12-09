import Foundation

enum StudyMasteryLevel: String, CaseIterable, Sendable {
    case apprentice
    case guru
    case master
    case enlightened
    case burned

    static let guruStabilityDays: Double = 7

    var rank: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }
}

extension StudyCard {
    var fsrsStability: Double? {
        guard case let .number(value) = state.scheduler?["stability"] else { return nil }
        return value
    }

    var effectiveMasteryLevel: StudyMasteryLevel {
        if ["new", "learning", "relearning"].contains(state.queueState) {
            return .apprentice
        }
        if let masteryLevel, let level = StudyMasteryLevel(rawValue: masteryLevel) {
            return level
        }
        return fsrsMasteryLevel
    }

    func schedulerStateAfterReview(_ rating: ReviewRating, schedule: FSRSReviewSchedule) -> JSONValue {
        let next = schedule.schedulerState
        guard rating == .hard, fsrsMasteryLevel == .apprentice,
              schedule.queueState == "review", case let .number(stability) = next["stability"],
              stability >= StudyMasteryLevel.guruStabilityDays else { return next }
        return next.replacingObjectValues(["mastery_hold": .string("apprentice")])
    }

    var fsrsMasteryLevel: StudyMasteryLevel {
        if state.scheduler?["mastery_hold"] == .string("apprentice") { return .apprentice }
        if ["new", "learning", "relearning"].contains(state.queueState) {
            return .apprentice
        }
        let stability = fsrsStability ?? 0
        switch stability {
        case 365...: return .burned
        case 90...: return .enlightened
        case 30...: return .master
        case StudyMasteryLevel.guruStabilityDays...: return .guru
        default: return .apprentice
        }
    }
}
