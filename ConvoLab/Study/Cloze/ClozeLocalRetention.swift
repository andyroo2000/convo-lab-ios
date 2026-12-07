import Foundation

enum ClozeLocalRetention {
    static func referencedLeases(_ state: ClozeLocalSnapshot) -> Set<String> {
        Set(state.leaseIDs.values)
            .union(state.prompts.values.map(\.leaseID))
            .union(state.pending.map(\.leaseID))
    }

    static func trimOutcomes(_ state: inout ClozeLocalSnapshot) {
        let protected = Set(state.pending.map { $0.event.attemptId })
            .union(state.prompts.values.map { $0.event.attemptId })
        let recent = Set(state.outcomes.keys.sorted().suffix(100))
        state.outcomes = state.outcomes.filter { protected.contains($0.key) || recent.contains($0.key) }
    }
}
