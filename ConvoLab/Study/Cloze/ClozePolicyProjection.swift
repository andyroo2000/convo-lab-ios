import Foundation

enum ClozePolicyProjection {
    struct Card {
        let role: String
        let introduced: Bool
        let keep: Bool
    }
    struct Environment {
        let productionActive: Bool
        let recognitionMastery: StudyMasteryLevel
    }
    static func availableAt(cardID: String, lease: ClozePreparedLease, progress: ClozeLocalProgress) -> Date? {
        guard let projection = lease.snapshot.policyProjection, let state = progress.policy else {
            return lease.snapshot.target.cards.first(where: { $0.id == cardID })?.availableAt
        }
        guard projection.version == 1, let policy = try? ClozeLearningPolicy.decode(lease.snapshot.target.policy),
              let card = progress.cards[cardID],
              let baseline = lease.snapshot.cards.first(where: { $0.id == cardID })?.availableWithoutPolicyAt else { return nil }
        let role = role(cardID, snapshot: lease.snapshot)
        let needsMastery = role == "production" && policy.path == .recognitionFirst && policy.unlockAfter != .successfulRetrieval
        let mastery = needsMastery ? recognitionMastery(snapshot: lease.snapshot, cards: progress.cards) : .apprentice
        let member = Card(role: role, introduced: card.state.introducedAt != nil, keep: policy.keepCardIds.contains(cardID))
        let environment = Environment(productionActive: projection.productionActive, recognitionMastery: mastery)
        guard reason(card: member, policy: policy, state: state, environment: environment) == nil else { return nil }
        return baseline
    }

    static func role(_ cardID: String, snapshot: ClozePreparedSnapshot) -> String {
        if cardID == snapshot.productionCardId { return "production" }
        return snapshot.target.policy["roles"]?[cardID]?.stringValue
            ?? snapshot.target.cards.first(where: { $0.id == cardID })?.role ?? "comprehension"
    }

    private static func recognitionMastery(snapshot: ClozePreparedSnapshot, cards: [String: StudyCard]) -> StudyMasteryLevel {
        cards.values.filter { ["audio", "meaning"].contains(role($0.reviewCardID, snapshot: snapshot)) }
            .map(\.fsrsMasteryLevel).max(by: { $0.rank < $1.rank }) ?? .apprentice
    }

    static func reason(card: Card, policy: ClozeLearningPolicy, state: ClozePolicyProgress, environment: Environment) -> String? {
        let active = policy.enabled && environment.productionActive
        if card.role == "production" {
            guard active else { return "production_disabled" }
            return production(card: card, policy: policy, state: state, mastery: environment.recognitionMastery)
        }
        guard active, !card.keep else { return nil }
        if card.role == "duplicate_production" { return "duplicate_production_retired" }
        if policy.path == .keepBoth { return nil }
        switch card.role {
        case "meaning": return meaning(policy: policy, state: state)
        case "audio": return audio(introduced: card.introduced, policy: policy, state: state)
        default: return nil
        }
    }

    private static func production(card: Card, policy: ClozeLearningPolicy, state: ClozePolicyProgress, mastery: StudyMasteryLevel) -> String? {
        if policy.path != .recognitionFirst || card.introduced { return nil }
        let unlocked: Bool
        switch policy.unlockAfter {
        case .successfulRetrieval: unlocked = state.recognitionRun.hasSuccess
        case .guru: unlocked = mastery.rank >= StudyMasteryLevel.guru.rank
        case .master: unlocked = mastery.rank >= StudyMasteryLevel.master.rank
        }
        return unlocked ? nil : "recognition_first"
    }

    private static func meaning(policy: ClozeLearningPolicy, state: ClozePolicyProgress) -> String? {
        guard state.activatedAt != nil, policy.replaceMeaning, !policy.keepMeaning else { return nil }
        return state.meaningRetirementEarned ? "meaning_retired" : "meaning_paused"
    }

    private static func audio(introduced: Bool, policy: ClozeLearningPolicy, state: ClozePolicyProgress) -> String? {
        if policy.keepListening { return nil }
        if policy.replaceAudio && state.audioRetirementEarned { return "audio_retired" }
        return policy.path == .productionFirst && !state.productionSuccess && !introduced ? "production_first" : nil
    }
}
