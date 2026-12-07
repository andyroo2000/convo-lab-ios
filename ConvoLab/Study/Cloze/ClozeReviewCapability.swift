import Foundation

enum ClozeReviewCapability {
    nonisolated static func supports(_ path: String) -> Bool {
        if ["/api/study/session/start", "/api/study/overview", "/api/study/offline-reserve",
            "/api/study/lessons/start", "/api/study/piles"].contains(path) { return true }
        let parts = path.split(separator: "/")
        return parts.count == 6 && parts.prefix(3).joined(separator: "/") == "api/study/introduction-cohorts"
            && parts.suffix(2).joined(separator: "/") == "lessons/start"
    }
}
