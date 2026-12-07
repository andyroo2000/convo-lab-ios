import Foundation

struct ClozeConversionRepository {
    let api: APIClient
    let token: String

    func search(_ query: String, cursor: String? = nil) async throws -> StudyCardListResponse {
        var items = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "per_page", value: "30")]
        if let cursor { items.append(.init(name: "cursor", value: cursor)) }
        return try await api.request("/api/study/cards", query: items, authorizationToken: token)
    }

    func preview(_ pending: ClozePendingConversion) async throws -> ClozeConversionPlan {
        let result: ClozeConversionPlanResponse = try await api.request(path(pending.id), method: "PUT",
            body: ClozeConversionPreviewInput(definition: pending.definition), authorizationToken: token)
        guard result.plan.id == pending.id, result.plan.definition.targetId == pending.definition.targetId else { throw APIClientError.invalidResponse }
        return result.plan
    }

    func apply(_ pending: ClozePendingConversion) async throws -> ClozeTarget {
        guard let receipt = pending.receipt else { throw APIClientError.invalidResponse }
        let result: ClozeConversionApplyResponse = try await api.request(path(pending.id) + "/apply", method: "POST",
            body: receipt, authorizationToken: token)
        guard result.plan.id == pending.id, result.plan.appliedAt != nil,
              result.target.id == pending.definition.targetId else { throw APIClientError.invalidResponse }
        return result.target
    }

    private func path(_ id: String) -> String { "/api/study/cloze-conversions/\(id)" }

    func appliedTarget(_ id: String) async throws -> ClozeTarget? {
        let response: ClozeTargetsResponse = try await api.request("/api/study/cloze-pilot", authorizationToken: token)
        return response.targets.first { $0.id == id }
    }
}
