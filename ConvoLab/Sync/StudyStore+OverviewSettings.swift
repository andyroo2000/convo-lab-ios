import Foundation
import SwiftData

extension StudyStore {
    @discardableResult
    func refreshCapabilities() async -> Bool {
        guard let userID = activeUserID else { return false }
        let activationGeneration = accountActivationGeneration
        do {
            let response: StudyCapabilities = try await api.request(
                "/api/study/capabilities"
            )
            guard isCurrentActivation(userID, generation: activationGeneration) else {
                return false
            }
            capabilities = response
            return true
        } catch {
            // The compiled contract remains available for offline startup and
            // older deployments. The next foreground sync retries this read.
            return false
        }
    }

    private func fetchOverview(timeZone: TimeZone) async throws -> StudyOverview {
        try await api.request(
            "/api/study/overview",
            query: [URLQueryItem(name: "time_zone", value: timeZone.identifier)]
        )
    }

    // The saved queue can contain cards already reviewed elsewhere. Only the dashboard
    // uses these temporary totals. The session and offline snapshot stay intact.
    func startDashboardRefresh() {
        clearDashboardRefresh()
        guard let userID = activeUserID, !lessonSessionIsPresented else { return }
        let generation = accountActivationGeneration
        dashboardRefreshTask = Task { [weak self] in
            guard !Task.isCancelled,
                  let refreshed = try? await self?.fetchOverview(timeZone: .autoupdatingCurrent),
                  let self, !Task.isCancelled,
                  isCurrentActivation(userID, generation: generation),
                  let pending = try? reviewOutbox.pendingState() else { return }
            showDashboardCounts(from: refreshed, pending: pending)
        }
    }

    private func showDashboardCounts(from refreshed: StudyOverview, pending: PendingReviewState) {
        guard clozeStudy.outbox.pendingTargetIDs.isEmpty,
              (try? cardActionOutbox.pendingDeliverableCount()) == 0,
              (try? cardOutbox.pendingDeleteIdentifiers().isEmpty) == true else { return }
        syncingDashboardCounts = StudySessionCounts.calculate(
            cards: [],
            overview: refreshed.reconcilingPendingReviews(pending, with: overview),
            retainedFailedCardIDs: pending.retainedFailedCardIDs,
            resolvedFailedCardIDs: pending.resolvedFailedCardIDs
        )
    }

    func clearDashboardRefresh() {
        dashboardRefreshTask?.cancel()
        dashboardRefreshTask = nil
        syncingDashboardCounts = nil
    }

    func refreshOverview(timeZone: TimeZone = .autoupdatingCurrent) async {
        guard let userID = activeUserID else { return }
        let activationGeneration = accountActivationGeneration
        let scheduledReviewRevision = reviewOutboxRevision
        let settingsMutationRevision = studySettingsMutationRevision
        let refreshID = UUID()
        overviewRefreshID = refreshID
        isRefreshingOverview = true
        overviewRefreshErrorMessage = nil

        defer {
            if isCurrentActivation(userID, generation: activationGeneration),
               overviewRefreshID == refreshID {
                isRefreshingOverview = false
            }
        }

        do {
            let refreshed = try await fetchOverview(timeZone: timeZone)
            guard isCurrentActivation(userID, generation: activationGeneration),
                  overviewRefreshID == refreshID else { return }
            let responseSettings = StudySettingsPolicy.settings(
                from: refreshed,
                fallbackReviewTimeBudget: resolvedReviewTimeBudget(),
                existingLaneWeights: studySettings?.newCardLaneWeights,
                capabilities: capabilities
            )
            let canPublishResponseSettings = studySettingsMutationRevision
                == settingsMutationRevision
            let appliedSettings = canPublishResponseSettings
                ? responseSettings
                : studySettings ?? responseSettings
            let pending = reviewOutboxRevision == scheduledReviewRevision ? try reviewOutbox.pendingState() : nil
            let source = pending.map { reconcileReviewOverview(refreshed, pending: $0) } ?? overview
            let updatingDashboard = dashboardRefreshTask != nil || syncingDashboardCounts != nil
            if let source {
                setOverview(StudySettingsPolicy.applying(
                    appliedSettings, to: source, preservingJLPTMasteryFrom: overview
                ))
            }
            // Opening Time also fetches the overview. Keep that newer count visible
            // until the card feed and the review session have caught up.
            if updatingDashboard, let pending {
                showDashboardCounts(from: refreshed, pending: pending)
            }
            if canPublishResponseSettings {
                studySettings = responseSettings
            }
        } catch {
            guard isCurrentActivation(userID, generation: activationGeneration),
                  overviewRefreshID == refreshID else { return }
            overviewRefreshErrorMessage = error.localizedDescription
        }
    }

    func reconcileReviewOverview(
        _ server: StudyOverview,
        pending: PendingReviewState
    ) -> StudyOverview {
        apply(pending)
        return server.reconcilingPendingReviews(pending, with: overview)
    }

    func refreshStudySettings() async {
        guard let userID = activeUserID else { return }
        let activationGeneration = accountActivationGeneration
        let mutationRevision = studySettingsMutationRevision
        let refreshID = UUID()
        studySettingsRefreshID = refreshID
        do {
            let response: StudySettings = try await api.request("/api/study/settings")
            guard isCurrentActivation(
                userID,
                generation: activationGeneration
            ), studySettingsRefreshID == refreshID,
               studySettingsMutationRevision == mutationRevision
            else { return }
            let resolvedResponse = StudySettingsPolicy.resolving(
                response,
                fallbackReviewTimeBudget: resolvedReviewTimeBudget(),
                capabilities: capabilities
            )
            studySettings = resolvedResponse
            if let current = overview {
                setOverview(StudySettingsPolicy.applying(resolvedResponse, to: current))
            }
            studySettingsErrorMessage = nil
        } catch {
            guard isCurrentActivation(
                userID,
                generation: activationGeneration
            ), studySettingsRefreshID == refreshID,
               studySettingsMutationRevision == mutationRevision
            else { return }
            studySettingsErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func updateNewCardsPerDay(_ value: Int) async -> Bool {
        await updateStudySettings(
            newCardsPerDay: value,
            lessonBatchSize: studySettings?.lessonBatchSize
                ?? overview?.lessonBatchSize
                ?? capabilities.settings.lessonBatchSize.default,
            newCardLaneWeights: studySettings?.newCardLaneWeights
        )
    }

    @discardableResult
    func updateStudySettings(
        newCardsPerDay: Int,
        lessonBatchSize: Int,
        reviewTimeBudgetMinutes: Int? = nil,
        newCardLaneWeights: StudyNewCardLaneWeights? = nil
    ) async -> Bool {
        guard
            let userID = activeUserID,
            StudySettingsPolicy.accepts(
                newCardsPerDay: newCardsPerDay,
                lessonBatchSize: lessonBatchSize,
                reviewTimeBudgetMinutes: reviewTimeBudgetMinutes,
                newCardLaneWeights: newCardLaneWeights,
                capabilities: capabilities
            )
        else { return false }
        let activationGeneration = accountActivationGeneration
        studySettingsMutationRevision += 1
        let updateID = UUID()
        studySettingsUpdateID = updateID
        isUpdatingStudySettings = true
        studySettingsErrorMessage = nil
        defer {
            if isCurrentActivation(userID, generation: activationGeneration),
               studySettingsUpdateID == updateID
            {
                isUpdatingStudySettings = false
                studySettingsUpdateID = nil
            }
        }

        do {
            let response: StudySettings = try await api.request(
                "/api/study/settings",
                method: "PATCH",
                body: UpdateStudySettingsRequest(
                    newCardsPerDay: newCardsPerDay,
                    lessonBatchSize: lessonBatchSize,
                    reviewTimeBudgetMinutes: reviewTimeBudgetMinutes,
                    newCardLaneWeights: newCardLaneWeights
                )
            )
            guard isCurrentActivation(
                userID,
                generation: activationGeneration
            ), studySettingsUpdateID == updateID else { return false }
            studySettingsMutationRevision += 1
            let resolvedResponse = StudySettingsPolicy.resolving(
                response,
                requestedReviewTimeBudget: reviewTimeBudgetMinutes,
                requestedLaneWeights: newCardLaneWeights,
                fallbackReviewTimeBudget: resolvedReviewTimeBudget(),
                capabilities: capabilities
            )
            studySettings = resolvedResponse
            if let current = overview {
                setOverview(StudySettingsPolicy.applying(resolvedResponse, to: current))
            }
            // The server may now admit a different set of new cards and build a
            // different offline reserve. Force the next Study-page entry to refresh.
            lastSyncAt = nil
            lastSessionRefreshAt = nil
            return true
        } catch {
            guard isCurrentActivation(
                userID,
                generation: activationGeneration
            ), studySettingsUpdateID == updateID else { return false }
            studySettingsErrorMessage = error.localizedDescription
            return false
        }
    }

    func loadCachedOverview(userID: Int) {
        var descriptor = FetchDescriptor<LocalStudyOverviewSnapshot>(
            predicate: #Predicate { $0.userID == userID }
        )
        descriptor.fetchLimit = 1
        guard let snapshot = try? overviewContext.fetch(descriptor).first else { return }
        overviewSnapshot = snapshot
        guard let cachedOverview = try? StorageCodec.decoder.decode(
                StudyOverview.self,
                from: snapshot.payload
            ) else { return }

        overview = cachedOverview
        studySettings = StudySettingsPolicy.settings(
            from: cachedOverview,
            fallbackReviewTimeBudget: cachedOverview.reviewTimeBudgetMinutes
                ?? capabilities.settings.reviewTimeBudgetMinutes.default,
            existingLaneWeights: studySettings?.newCardLaneWeights,
            capabilities: capabilities
        )
    }

    func setOverview(
        _ value: StudyOverview,
        persistImmediately: Bool = true
    ) {
        overview = value
        guard let userID = activeUserID else { return }

        do {
            let payload = try StorageCodec.encoder.encode(value)
            let snapshot: LocalStudyOverviewSnapshot
            if let overviewSnapshot, overviewSnapshot.userID == userID {
                snapshot = overviewSnapshot
            } else {
                var descriptor = FetchDescriptor<LocalStudyOverviewSnapshot>(
                    predicate: #Predicate { $0.userID == userID }
                )
                descriptor.fetchLimit = 1
                if let existing = try overviewContext.fetch(descriptor).first {
                    snapshot = existing
                } else {
                    snapshot = LocalStudyOverviewSnapshot(userID: userID, payload: payload)
                    overviewContext.insert(snapshot)
                }
                overviewSnapshot = snapshot
            }
            snapshot.payload = payload
            snapshot.updatedAt = .now
            if persistImmediately {
                persistPendingOverviewSnapshot()
            } else {
                scheduleOverviewSnapshotSave()
            }
        } catch {
            // The snapshot is a disposable presentation cache. Study cards and
            // queued reviews remain durable even if this best-effort save fails.
            overviewContext.rollback()
            overviewSnapshot = nil
        }
    }

    private func scheduleOverviewSnapshotSave() {
        overviewSnapshotSaveTask?.cancel()
        overviewSnapshotSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.persistPendingOverviewSnapshot()
        }
    }

    func persistPendingOverviewSnapshot() {
        overviewSnapshotSaveTask?.cancel()
        overviewSnapshotSaveTask = nil
        guard overviewContext.hasChanges else { return }
        do {
            try overviewContext.save()
        } catch {
            // This dedicated context contains only the disposable presentation
            // snapshot, so rollback can never discard cards or outbox mutations.
            overviewContext.rollback()
            overviewSnapshot = nil
        }
    }

}
