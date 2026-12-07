import Foundation

enum ClozeLocalRetention {
    static func referencedLeases(_ state: ClozeLocalSnapshot) -> Set<String> {
        Set(state.leaseIDs.values)
            .union(state.prompts.values.map(\.leaseID))
            .union(state.pending.map(\.leaseID))
            .union(state.playbacks.map(\.leaseID))
            .union(state.reports.map(\.leaseID))
            .union(state.undos.map(\.leaseID))
    }

    static func trimOutcomes(_ state: inout ClozeLocalSnapshot) {
        let protected = Set(state.pending.map { $0.event.attemptId })
            .union(state.prompts.values.map { $0.event.attemptId })
            .union(state.playbacks.map(\.attemptID))
            .union(state.reports.map(\.attemptID))
            .union(state.undos.map(\.attemptID))
        let dates = state.outcomeRecordedAt
        let recent = Set(state.outcomes.keys.sorted {
            let left = dates[$0] ?? .distantPast
            let right = dates[$1] ?? .distantPast
            return left == right ? $0 < $1 : left < right
        }.suffix(100))
        state.outcomes = state.outcomes.filter { protected.contains($0.key) || recent.contains($0.key) }
        state.outcomeRecordedAt = dates.filter { state.outcomes[$0.key] != nil }
    }
}
