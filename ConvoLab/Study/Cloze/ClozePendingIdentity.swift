import Foundation

enum ClozePendingIdentity {
    enum Conflict: LocalizedError {
        case duplicateReceipt
        case changedReceipt
        var errorDescription: String? {
            switch self {
            case .duplicateReceipt: "Each cloze phase needs its own receipt identity."
            case .changedReceipt: "A queued cloze receipt cannot be changed."
            }
        }
    }

    static func validate(_ pending: [ClozePendingUpload], replacing previous: [ClozePendingUpload]) throws {
        var seen = Set<String>()
        let existing = Dictionary(previous.map { ($0.id, $0.event) }, uniquingKeysWith: { first, _ in first })
        for upload in pending {
            guard seen.insert(upload.id).inserted else { throw Conflict.duplicateReceipt }
            if let prior = existing[upload.id], prior != upload.event { throw Conflict.changedReceipt }
        }
    }
    static func validatePlaybacks(_ pending: [ClozePendingPlayback], replacing previous: [ClozePendingPlayback]) throws {
        var seen = Set<String>()
        let existing = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for upload in pending {
            guard seen.insert(upload.id).inserted else { throw Conflict.duplicateReceipt }
            if let prior = existing[upload.id], !prior.matches(upload) { throw Conflict.changedReceipt }
        }
    }

    static func validateReports(_ pending: [ClozePendingReport], replacing previous: [ClozePendingReport]) throws {
        var seen = Set<String>()
        let existing = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for upload in pending {
            guard seen.insert(upload.id).inserted else { throw Conflict.duplicateReceipt }
            if let prior = existing[upload.id], !prior.matches(upload) { throw Conflict.changedReceipt }
        }
    }

}
