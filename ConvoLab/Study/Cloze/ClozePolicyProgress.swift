import Foundation

struct ClozePolicyProgress: nonisolated Codable, Sendable {
    var productionSuccess: Bool
    var meaningRetirementEarned: Bool
    var audioRetirementEarned: Bool
    var activatedAt: Date?
    var recognitionRun: ClozeRecognitionRun
    var audioRun: ClozeRecognitionRun

    static func from(_ snapshot: ClozePreparedSnapshot) throws -> Self? {
        guard let projection = snapshot.policyProjection else { return nil }
        guard projection.version == 1 else { throw ClozeProjectionError.missingEvidence }
        let evidence = snapshot.target.evidence
        guard let recognition = evidence["recognitionRun"], let audio = evidence["audioRun"] else { throw ClozeProjectionError.missingEvidence }
        return Self(productionSuccess: evidence["productionSuccess"] == .bool(true),
            meaningRetirementEarned: evidence["meaningRetirementEarned"] == .bool(true),
            audioRetirementEarned: evidence["audioRetirementEarned"] == .bool(true), activatedAt: projection.activatedAt,
            recognitionRun: try StorageCodec.decoder.decode(ClozeRecognitionRun.self, from: StorageCodec.encoder.encode(recognition)),
            audioRun: try StorageCodec.decoder.decode(ClozeRecognitionRun.self, from: StorageCodec.encoder.encode(audio)))
    }

    mutating func accept(_ event: ClozeOfflineEvent, role: String, productionRun: ClozeProductionRun,
                         usableContexts: Int, sameDayRelearning: Bool, previousExposure: Date?) {
        if role == "production" { activatedAt = activatedAt ?? event.shownAt }
        guard event.kind == .review else { return }
        recordRetrieval(event, role: role, sameDayRelearning: sameDayRelearning, previousExposure: previousExposure)
        let ready = usableContexts >= 2 && productionRun.ready
        meaningRetirementEarned = meaningRetirementEarned || ready
        audioRetirementEarned = audioRetirementEarned || (ready && audioRun.listeningReady(activatedAt: activatedAt))
    }
    private mutating func recordRetrieval(_ event: ClozeOfflineEvent, role: String, sameDayRelearning: Bool, previousExposure: Date?) {
        if role == "production", ["hard", "good", "easy"].contains(event.rating ?? "") { productionSuccess = true }
        if ["audio", "meaning"].contains(role) {
            recognitionRun.accept(event, sameDayRelearning: sameDayRelearning, previousExposure: previousExposure)
        }
        if role == "audio" { audioRun.accept(event, sameDayRelearning: sameDayRelearning, previousExposure: previousExposure) }
    }
}
