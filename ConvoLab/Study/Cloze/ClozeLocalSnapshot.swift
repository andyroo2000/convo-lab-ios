import Foundation

struct ClozeLocalSnapshot: nonisolated Codable, Sendable {
    var undos: [ClozePendingUndo] = []
    var reports: [ClozePendingReport] = []
    var playbacks: [ClozePendingPlayback] = []
    var progress: [String: ClozeLocalProgress] = [:]
    var leaseIDs: [String: String] = [:]
    var introductionRequests: [String: String] = [:]
    var preparing: [String: String] = [:]
    var prompts: [String: ClozeFrozenPrompt] = [:]
    var pending: [ClozePendingUpload] = []
    var edits: [ClozeReviewEdit] = []
    var outcomes: [String: ClozeOfflineOutcome] = [:]
    var outcomeRecordedAt: [String: Date] = [:]
    var legacyLeases: [String: ClozePreparedLease] = [:]

    init() {}

    enum CodingKeys: String, CodingKey {
        case edits
        case undos, reports, playbacks, introductionRequests, progress, leaseIDs, preparing, prompts, pending, outcomes, outcomeRecordedAt
        case legacyLeases = "leases"
    }

    nonisolated init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        undos = try fields.decodeIfPresent([ClozePendingUndo].self, forKey: .undos) ?? []
        reports = try fields.decodeIfPresent([ClozePendingReport].self, forKey: .reports) ?? []
        playbacks = try fields.decodeIfPresent([ClozePendingPlayback].self, forKey: .playbacks) ?? []
        progress = try fields.decodeIfPresent([String: ClozeLocalProgress].self, forKey: .progress) ?? [:]
        leaseIDs = try fields.decodeIfPresent([String: String].self, forKey: .leaseIDs) ?? [:]
        introductionRequests = try fields.decodeIfPresent([String: String].self, forKey: .introductionRequests) ?? [:]
        preparing = try fields.decode([String: String].self, forKey: .preparing)
        prompts = try fields.decode([String: ClozeFrozenPrompt].self, forKey: .prompts)
        pending = try fields.decode([ClozePendingUpload].self, forKey: .pending)
        edits = try fields.decodeIfPresent([ClozeReviewEdit].self, forKey: .edits) ?? []
        outcomes = try fields.decode([String: ClozeOfflineOutcome].self, forKey: .outcomes)
        outcomeRecordedAt = try fields.decodeIfPresent([String: Date].self, forKey: .outcomeRecordedAt) ?? [:]
        legacyLeases = try fields.decodeIfPresent([String: ClozePreparedLease].self, forKey: .legacyLeases) ?? [:]
    }
}
