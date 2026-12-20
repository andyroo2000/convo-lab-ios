import CryptoKit
import Foundation
import SwiftData

@Observable
final class MediaCache {
    typealias AccountDeletionFileRemoval = @Sendable (URL) async -> Bool

    private struct BatchPreparationResult {
        var preparedKeys: Set<String> = []
        var deferredKeys: Set<String> = []
        var encounteredFailure = false
    }

    private static let deferredDeletionCategory = "deferred-deletion"
    private static let processStartedAt = Date.now
    private static let batchSize = 20

    private let api: APIClient
    private let context: ModelContext
    private let rootURL: URL
    private let accountDeletionFileRemoval: AccountDeletionFileRemoval
    private let diagnostics: NativeDiagnostics

    private(set) var activeDownloads = 0
    @ObservationIgnored private var activeUserID: Int?
    @ObservationIgnored private var ownershipGeneration = 0
    @ObservationIgnored private var inFlightDownloads: [String: Task<URL, Error>] = [:]
    @ObservationIgnored private var inFlightRefreshes: [String: Task<URL, Error>] = [:]

    init(
        initialUserID: Int? = nil,
        api: APIClient,
        context: ModelContext,
        diagnostics: NativeDiagnostics = .shared,
        accountDeletionFileRemoval: @escaping AccountDeletionFileRemoval = MediaCache.removeFileOffMain
    ) {
        self.api = api
        self.context = context
        self.diagnostics = diagnostics
        self.accountDeletionFileRemoval = accountDeletionFileRemoval
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        rootURL = applicationSupport.appending(path: "OfflineMedia", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(
            at: rootURL,
            withIntermediateDirectories: true
        )
        try? purgeDeferredDeletionsFromPreviousLaunch()
        if let initialUserID {
            activate(userID: initialUserID)
        }
    }

    func activate(userID: Int) {
        guard activeUserID != userID else { return }
        ownershipGeneration += 1
        inFlightDownloads.values.forEach { $0.cancel() }
        inFlightRefreshes.values.forEach { $0.cancel() }
        inFlightDownloads.removeAll()
        inFlightRefreshes.removeAll()
        activeUserID = userID
    }

    func deactivate() {
        ownershipGeneration += 1
        inFlightDownloads.values.forEach { $0.cancel() }
        inFlightRefreshes.values.forEach { $0.cancel() }
        inFlightDownloads.removeAll()
        inFlightRefreshes.removeAll()
        activeUserID = nil
    }

    func localURL(for remoteURL: URL, cacheKey explicitCacheKey: String? = nil) -> URL? {
        guard let userID = activeUserID else { return nil }
        let cacheKey = explicitCacheKey ?? Self.stableCacheKey(for: remoteURL)
        var descriptor = FetchDescriptor<CachedMediaRecord>(
            predicate: #Predicate { $0.userID == userID && $0.remoteURL == cacheKey }
        )
        descriptor.fetchLimit = 1
        guard let record = try? context.fetch(descriptor).first else {
            return nil
        }
        // Retired revisions may remain on disk while an AVPlayer from this
        // process is still reading them, but they must never become cache hits.
        guard record.category != Self.deferredDeletionCategory else {
            return nil
        }
        let url = rootURL.appending(path: record.relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            context.delete(record)
            try? context.save()
            return nil
        }
        record.lastAccessedAt = .now
        try? context.save()
        return url
    }

    @discardableResult
    func download(
        _ remoteURL: URL,
        category: String,
        cacheKey explicitCacheKey: String? = nil
    ) async throws -> URL {
        guard let userID = activeUserID else {
            throw CancellationError()
        }
        let cacheKey = explicitCacheKey ?? Self.stableCacheKey(for: remoteURL)
        let taskKey = "\(userID):\(cacheKey)"
        if let refresh = inFlightRefreshes[taskKey] {
            return try await refresh.value
        }
        if let existing = localURL(for: remoteURL, cacheKey: cacheKey) {
            return existing
        }

        if let existingDownload = inFlightDownloads[taskKey] {
            return try await existingDownload.value
        }

        let download = Task { @MainActor [self] in
            try await performDownload(
                remoteURL,
                category: category,
                cacheKey: cacheKey
            )
        }
        inFlightDownloads[taskKey] = download
        defer { inFlightDownloads[taskKey] = nil }
        return try await download.value
    }

    private func performDownload(
        _ remoteURL: URL,
        category: String,
        cacheKey: String
    ) async throws -> URL {
        guard let userID = activeUserID else {
            throw CancellationError()
        }
        activeDownloads += 1
        defer { activeDownloads -= 1 }

        let (temporaryURL, response) = try await api.download(remoteURL)
        do {
            try Task.checkCancellation()
            guard activeUserID == userID else {
                throw CancellationError()
            }
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
        return try persistTemporaryFile(
            temporaryURL,
            mimeType: response.mimeType,
            remoteURL: remoteURL,
            category: category,
            cacheKey: cacheKey,
            userID: userID
        )
    }

    private func persistTemporaryFile(
        _ temporaryURL: URL,
        mimeType: String?,
        remoteURL: URL,
        category: String,
        cacheKey: String,
        userID: Int
    ) throws -> URL {
        guard activeUserID == userID else {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw CancellationError()
        }
        let mimeExtension = mimeType.flatMap(Self.fileExtension(for:))
        let remoteExtension = remoteURL.pathExtension.isEmpty ? nil : remoteURL.pathExtension
        let fileExtension = mimeExtension ?? remoteExtension ?? "bin"
        let digest = SHA256.hash(data: Data("\(userID):\(cacheKey)".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let filename = "\(digest).\(fileExtension)"
        let destination = rootURL.appending(path: filename)

        if FileManager.default.fileExists(atPath: destination.path) {
            // Atomic replacement keeps already-open reader handles valid while
            // ensuring a retired exact-key retry receives the newly fetched bytes.
            _ = try FileManager.default.replaceItemAt(
                destination,
                withItemAt: temporaryURL,
                backupItemName: nil,
                options: .usingNewMetadataOnly
            )
        } else {
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        let bytes = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        var descriptor = FetchDescriptor<CachedMediaRecord>(
            predicate: #Predicate { $0.userID == userID && $0.remoteURL == cacheKey }
        )
        descriptor.fetchLimit = 1
        if let record = try context.fetch(descriptor).first {
            let previousURL = rootURL.appending(path: record.relativePath)
            record.relativePath = filename
            record.byteCount = bytes
            record.category = category
            record.lastAccessedAt = .now
            if previousURL != destination {
                try? FileManager.default.removeItem(at: previousURL)
            }
        } else {
            context.insert(CachedMediaRecord(
                remoteURL: cacheKey,
                userID: userID,
                relativePath: filename,
                byteCount: bytes,
                category: category
            ))
        }
        try context.save()
        return destination
    }

    func prepare(urls: [URL], category: String) async {
        guard let userID = activeUserID else { return }
        let operationGeneration = ownershipGeneration
        let uniqueURLs = Array(Set(urls))
        let uncachedURLs = uniqueURLs.filter { localURL(for: $0) == nil }
        guard !uncachedURLs.isEmpty else { return }
        let diagnosticInterval = diagnostics.begin(
            .mediaPreparation,
            itemCount: uncachedURLs.count
        )
        var diagnosticOutcome: NativeDiagnosticOutcome = .cancelled
        defer {
            diagnostics.end(
                diagnosticInterval,
                outcome: diagnosticOutcome,
                itemCount: uncachedURLs.count
            )
        }
        let batchable = studyMediaByID(uncachedURLs)
        guard let batchResult = await prepareBatches(
            batchable,
            category: category,
            userID: userID,
            generation: operationGeneration
        ) else { return }
        guard isCurrentOperation(
            userID: userID,
            generation: operationGeneration
        ) else { return }
        guard let individualDownloadFailed = await prepareIndividualDownloads(
            uncachedURLs,
            excluding: batchResult.preparedKeys.union(batchResult.deferredKeys),
            category: category,
            userID: userID,
            generation: operationGeneration
        ) else { return }
        let allDeferred = Set(uncachedURLs.map(Self.stableCacheKey(for:)))
            .isSubset(of: batchResult.deferredKeys)
        diagnosticOutcome = if allDeferred {
            .discarded
        } else if batchResult.encounteredFailure || individualDownloadFailed {
            .failed
        } else {
            .succeeded
        }
    }

    private func studyMediaByID(_ urls: [URL]) -> [String: [URL]] {
        var grouped: [String: [URL]] = [:]
        for url in urls {
            guard let resource = api.sameOriginResourceURL(url.absoluteString),
                  let id = Self.studyMediaID(for: resource) else { continue }
            grouped[id, default: []].append(url)
        }
        return grouped
    }

    private func prepareBatches(
        _ batchable: [String: [URL]],
        category: String,
        userID: Int,
        generation: Int
    ) async -> BatchPreparationResult? {
        var aggregate = BatchPreparationResult()
        let ids = Array(batchable.keys)
        for offset in stride(from: 0, to: ids.count, by: Self.batchSize) {
            let end = min(offset + Self.batchSize, ids.count)
            guard let result = await prepareBatch(
                ids: Array(ids[offset..<end]),
                urlsByID: batchable,
                category: category,
                userID: userID,
                generation: generation
            ) else { return nil }
            aggregate.preparedKeys.formUnion(result.preparedKeys)
            aggregate.deferredKeys.formUnion(result.deferredKeys)
            aggregate.encounteredFailure = aggregate.encounteredFailure
                || result.encounteredFailure
            guard isCurrentOperation(userID: userID, generation: generation) else {
                return nil
            }
        }
        return aggregate
    }

    private func prepareIndividualDownloads(
        _ urls: [URL],
        excluding excludedKeys: Set<String>,
        category: String,
        userID: Int,
        generation: Int
    ) async -> Bool? {
        var encounteredFailure = false
        for url in urls where !excludedKeys.contains(Self.stableCacheKey(for: url)) {
            guard isCurrentOperation(userID: userID, generation: generation) else {
                return nil
            }
            do {
                _ = try await download(url, category: category)
            } catch {
                // Preparation is best effort. The owning screen can still stream while online.
                encounteredFailure = true
            }
        }
        return encounteredFailure
    }

    private func prepareBatch(
        ids: [String],
        urlsByID: [String: [URL]],
        category: String,
        userID: Int,
        generation: Int
    ) async -> BatchPreparationResult? {
        do {
            let response: StudyMediaBatchResponse = try await api.request(
                "/api/study/media/batch",
                method: "POST",
                body: StudyMediaBatchRequest(ids: ids)
            )
            guard isCurrentOperation(userID: userID, generation: generation) else {
                return nil
            }
            var result = BatchPreparationResult()
            for item in response.items where ids.contains(item.id.lowercased()) {
                // Both routes can reference one asset. Preserve each URL's existing offline key.
                for url in urlsByID[item.id.lowercased()] ?? [] {
                    if let key = try? cacheBatchItem(item, for: url, category: category, userID: userID) {
                        result.preparedKeys.insert(key)
                    }
                }
            }
            return result
        } catch let APIClientError.rejected(status, _)
            where [404, 405, 429].contains(status)
        {
            // Production may not have the batch endpoint yet, or its media
            // bucket may already be exhausted. Do not turn that condition
            // into a burst of individual requests that starves sync calls.
            var result = BatchPreparationResult()
            result.deferredKeys = Set(
                ids.flatMap { urlsByID[$0] ?? [] }.map(Self.stableCacheKey(for:))
            )
            return result
        } catch {
            // Other transient batch failures retain the individual-download
            // fallback so preparation remains best effort.
            var result = BatchPreparationResult()
            result.encounteredFailure = true
            return result
        }
    }

    private func cacheBatchItem(
        _ item: StudyMediaBatchResponse.Item, for url: URL, category: String, userID: Int
    ) throws -> String {
        let key = Self.stableCacheKey(for: url)
        let temporaryURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        try item.data.write(to: temporaryURL, options: .atomic)
        _ = try persistTemporaryFile(temporaryURL, mimeType: item.mimeType, remoteURL: url,
                                     category: category, cacheKey: key, userID: userID)
        return key
    }

    private static func studyMediaID(for url: URL) -> String? {
        let parts = url.path.split(separator: "/")
        guard parts.count == 4, parts[0] == "api" else { return nil }
        let id: String
        switch (parts[1], parts[2], parts[3]) {
        case ("study", "media", let value): id = String(value)
        case ("media-assets", let value, "content"): id = String(value)
        default: return nil
        }
        guard ClientIdentifier.isULID(id) else { return nil }
        return id.lowercased()
    }

    @discardableResult
    func refresh(_ remoteURL: URL, category: String) async throws -> URL {
        guard let userID = activeUserID else {
            throw CancellationError()
        }
        let cacheKey = Self.stableCacheKey(for: remoteURL)
        let taskKey = "\(userID):\(cacheKey)"
        if let refresh = inFlightRefreshes[taskKey] {
            return try await refresh.value
        }
        while let ordinaryDownload = inFlightDownloads[taskKey] {
            _ = try? await ordinaryDownload.value
        }
        if let refresh = inFlightRefreshes[taskKey] {
            return try await refresh.value
        }
        let refresh = Task { @MainActor [self] in
            try await performDownload(
                remoteURL,
                category: category,
                cacheKey: cacheKey
            )
        }
        inFlightRefreshes[taskKey] = refresh
        defer { inFlightRefreshes[taskKey] = nil }
        return try await refresh.value
    }

    func cachedKeys(for remoteURLs: [URL]) -> Set<String> {
        let desiredKeys = Set(remoteURLs.map(Self.stableCacheKey(for:)))
        return cachedKeys(forCacheKeys: desiredKeys)
    }

    func cachedKeys(forCacheKeys desiredKeys: Set<String>) -> Set<String> {
        guard let userID = activeUserID else { return [] }
        guard !desiredKeys.isEmpty else { return [] }

        let records = (try? context.fetch(
            FetchDescriptor<CachedMediaRecord>(
                predicate: #Predicate { $0.userID == userID }
            )
        )) ?? []
        var availableKeys: Set<String> = []
        var removedMissingRecord = false

        for record in records where
            record.category != Self.deferredDeletionCategory
                && desiredKeys.contains(record.remoteURL)
        {
            let url = rootURL.appending(path: record.relativePath)
            if FileManager.default.fileExists(atPath: url.path) {
                availableKeys.insert(record.remoteURL)
            } else {
                context.delete(record)
                removedMissingRecord = true
            }
        }

        if removedMissingRecord {
            try? context.save()
        }
        return availableKeys
    }

    func removeCachedItems(
        category: String,
        cacheKeyPrefix: String,
        keeping cacheKeyToKeep: String
    ) throws {
        guard let userID = activeUserID else { return }
        let desiredCategory = category
        let records = try context.fetch(
            FetchDescriptor<CachedMediaRecord>(
                predicate: #Predicate {
                    $0.userID == userID && $0.category == desiredCategory
                }
            )
        )
        for record in records where record.remoteURL.hasPrefix(cacheKeyPrefix) {
            guard
                record.category == category,
                record.remoteURL != cacheKeyToKeep,
                inFlightDownloads["\(userID):\(record.remoteURL)"] == nil,
                inFlightRefreshes["\(userID):\(record.remoteURL)"] == nil
            else {
                continue
            }
            // AVPlayer may still be reading this file. Retire it from normal
            // cache lookup now, then unlink it on a later process launch when
            // no player from this session can still hold the asset.
            record.category = Self.deferredDeletionCategory
            record.lastAccessedAt = .now
        }
        try context.save()
    }

    private func purgeDeferredDeletionsFromPreviousLaunch() throws {
        let records = try context.fetch(FetchDescriptor<CachedMediaRecord>())
        for record in records where
            record.category == Self.deferredDeletionCategory
                && record.lastAccessedAt < Self.processStartedAt
        {
            let url = rootURL.appending(path: record.relativePath)
            try? FileManager.default.removeItem(at: url)
            context.delete(record)
        }
        try context.save()
    }

    var totalByteCount: Int64 {
        guard let userID = activeUserID else { return 0 }
        let records = (try? context.fetch(
            FetchDescriptor<CachedMediaRecord>(
                predicate: #Predicate {
                    $0.userID == userID && $0.category != "deferred-deletion"
                }
            )
        )) ?? []
        return records.reduce(0) { $0 + $1.byteCount }
    }

    func clearDownloadedMedia() throws {
        guard let userID = activeUserID else { return }
        try deleteLocalData(userID: userID)
    }

    func deleteLocalData(userID: Int) throws {
        let records = try prepareLocalDataDeletion(userID: userID)
        for record in records {
            let url = rootURL.appending(path: record.relativePath)
            try? FileManager.default.removeItem(at: url)
            context.delete(record)
        }
        try context.save()
    }

    func deleteLocalDataForAccountDeletion(userID: Int) async throws {
        let records = try prepareLocalDataDeletion(userID: userID)
        var encounteredFailure = false
        for record in records {
            let url = rootURL.appending(path: record.relativePath)
            guard await accountDeletionFileRemoval(url) else {
                encounteredFailure = true
                continue
            }
            // Persist acknowledgement only after this file-removal attempt returns.
            // If the app exits first, the durable row makes the next launch retry it.
            context.delete(record)
            try context.save()
        }
        if encounteredFailure {
            throw AccountDeletionMediaCleanupError.fileRemovalFailed
        }
    }

    private nonisolated static func removeFileOffMain(_ url: URL) async -> Bool {
        await Task.detached(priority: .utility) {
            do {
                try FileManager.default.removeItem(at: url)
                return true
            } catch {
                // Missing already means the privacy cleanup has reached its goal.
                return !FileManager.default.fileExists(atPath: url.path)
            }
        }.value
    }

    private func prepareLocalDataDeletion(userID: Int) throws -> [CachedMediaRecord] {
        if activeUserID == userID {
            ownershipGeneration += 1
        }
        let taskPrefix = "\(userID):"
        let downloadKeys = inFlightDownloads.keys.filter { $0.hasPrefix(taskPrefix) }
        for key in downloadKeys {
            inFlightDownloads[key]?.cancel()
            inFlightDownloads[key] = nil
        }
        let refreshKeys = inFlightRefreshes.keys.filter { $0.hasPrefix(taskPrefix) }
        for key in refreshKeys {
            inFlightRefreshes[key]?.cancel()
            inFlightRefreshes[key] = nil
        }
        let records = try context.fetch(
            FetchDescriptor<CachedMediaRecord>(
                predicate: #Predicate { $0.userID == userID }
            )
        )
        return records
    }

    private func isCurrentOperation(userID: Int, generation: Int) -> Bool {
        activeUserID == userID && ownershipGeneration == generation
    }

    static func stableCacheKey(for url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.query = nil
        components.fragment = nil
        return components.string ?? url.path
    }

    private static func fileExtension(for mimeType: String) -> String? {
        switch mimeType {
        case "audio/mpeg": "mp3"
        case "audio/mp4", "audio/x-m4a": "m4a"
        case "audio/wav", "audio/x-wav": "wav"
        case "image/jpeg": "jpg"
        case "image/png": "png"
        case "image/webp": "webp"
        default: nil
        }
    }
}

private enum AccountDeletionMediaCleanupError: Error {
    case fileRemovalFailed
}
