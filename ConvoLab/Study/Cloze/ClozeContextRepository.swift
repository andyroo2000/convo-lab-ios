import Foundation

/// The editor captures its account token. Its owner validates the session after each await.
struct ClozeContextRepository {
    let api: APIClient
    let token: String

    func workspace(targetID: String) async throws -> ClozeContextWorkspace {
        let result: ClozeContextWorkspace = try await api.request(path(targetID), authorizationToken: token)
        guard result.target.id == targetID, result.contexts.allSatisfy({ $0.targetId == targetID }) else {
            throw APIClientError.invalidResponse
        }
        return result
    }

    func change(targetID: String, contextID: String, input: ClozeContextChange) async throws -> ClozeEditableContext {
        let result: ClozeContextResponse = try await api.request(path(targetID, contextID), method: "PUT",
            body: input, authorizationToken: token)
        guard result.context.id == contextID, result.context.targetId == targetID else { throw APIClientError.invalidResponse }
        return result.context
    }

    func generate(targetID: String, contextID: String, input: ClozeGenerationInput) async throws -> ClozeContextGeneration {
        let response: ClozeGenerationResponse = try await api.request(path(targetID, contextID) + "/generations",
            method: "POST", body: input, authorizationToken: token)
        let result = response.generation
        guard result.id == input.id, result.contextId == contextID, result.kind == input.kind,
              result.expectedVersion == input.expectedVersion else { throw APIClientError.invalidResponse }
        return result
    }

    func generation(targetID: String, contextID: String, id: String) async throws -> ClozeGenerationResponse {
        let result: ClozeGenerationResponse = try await api.request(path(targetID, contextID) + "/generations/\(id)",
            authorizationToken: token)
        guard result.generation.id == id, result.generation.contextId == contextID,
              result.context?.id == contextID, result.context?.targetId == targetID else { throw APIClientError.invalidResponse }
        return result
    }

    private func path(_ target: String, _ context: String? = nil) -> String {
        let base = "/api/study/cloze-pilot/\(target)/contexts"
        return context.map { base + "/" + $0 } ?? base
    }
}
