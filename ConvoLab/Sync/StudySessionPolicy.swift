import Foundation

enum StudySessionPolicy {
    static func eligibleCards(
        from candidates: [StudyCard],
        excluding identifiers: some Sequence<String>
    ) -> [StudyCard] {
        let excludedIdentifiers = StudyCardIdentity.normalized(identifiers)
        var seenIdentifiers: Set<String> = []
        return candidates.filter { card in
            guard card.isProgressionAvailable else { return false }
            let cardIdentifiers = StudyCardIdentity.identifiers(for: card)
            guard
                cardIdentifiers.isDisjoint(with: excludedIdentifiers),
                cardIdentifiers.isDisjoint(with: seenIdentifiers)
            else { return false }
            seenIdentifiers.formUnion(cardIdentifiers)
            return true
        }
    }

    /// Produces a deterministic queue for cards restored from local storage.
    /// Online sessions already arrive in the API's authoritative order.
    static func offlineOrderedCards(_ cards: [StudyCard]) -> [StudyCard] {
        cards.enumerated().sorted { leftEntry, rightEntry in
            let left = leftEntry.element
            let right = rightEntry.element
            let leftIsNew = left.state.queueState == "new"
            let rightIsNew = right.state.queueState == "new"
            if leftIsNew != rightIsNew {
                return !leftIsNew
            }
            if leftIsNew {
                return leftEntry.offset < rightEntry.offset
            }
            let leftDueAt = left.state.dueAt ?? .distantFuture
            let rightDueAt = right.state.dueAt ?? .distantFuture
            if leftDueAt != rightDueAt {
                return leftDueAt < rightDueAt
            }
            if left.id != right.id {
                return left.id < right.id
            }
            return leftEntry.offset < rightEntry.offset
        }
        .map(\.element)
    }

    static func nextOfflineDueAt(
        activeCards: [StudyCard],
        libraryCards: [StudyCard],
        at date: Date = .now
    ) -> Date? {
        let activeCardIdentifiers = activeCards.reduce(into: Set<String>()) {
            $0.formUnion(StudyCardIdentity.identifiers(for: $1))
        }
        return libraryCards.compactMap { card in
            guard card.isProgressionAvailable else { return nil }
            guard StudyCardIdentity.identifiers(for: card).isDisjoint(
                with: activeCardIdentifiers
            ) else { return nil }
            guard ["learning", "review", "relearning"].contains(card.state.queueState) else {
                return nil
            }
            return card.state.dueAt
        }
        .filter { $0 > date }
        .min()
    }
}

struct StudySessionCounts: Equatable {
    let failedDue: Int
    let reviewRemaining: Int
    let newRemaining: Int

    var hasRemainingReviews: Bool {
        failedDue > 0 || reviewRemaining > 0
    }

    var hasRemainingStudy: Bool {
        hasRemainingReviews || newRemaining > 0
    }

    func offlineReadinessTarget(
        loadedCardCount: Int,
        reserveNewCardTarget: Int
    ) -> Int {
        max(
            loadedCardCount,
            failedDue + reviewRemaining,
            reserveNewCardTarget
        )
    }

    static func calculate(
        cards: [StudyCard],
        overview: StudyOverview?,
        retainedFailedCardIDs: Set<String> = [],
        resolvedFailedCardIDs: Set<String> = [],
        at date: Date = .now
    ) -> StudySessionCounts {
        let loadedFailedDueCardIDs = Set(
            cards.lazy.filter {
                $0.state.failedAt != nil
                    && ($0.state.dueAt.map { $0 <= date } ?? true)
            }.map(\.id)
        )
        let pendingReviewedFailedCardIDs = retainedFailedCardIDs
            .union(resolvedFailedCardIDs)
        let authoritativeFailedDueCount = max(
            0,
            (overview?.failedDueCount ?? overview?.failedCount ?? 0)
                - pendingReviewedFailedCardIDs.count
        )
        let loadedNewRemaining = cards.count(where: {
            $0.state.failedAt == nil && $0.state.queueState == "new"
        })
        let newRemaining = overview?.newCount
            ?? loadedNewRemaining
        let loadedReviewRemaining = cards.count(where: {
            $0.state.failedAt == nil && $0.state.queueState != "new"
        })
        // A persisted overview is useful immediately at launch, but its due count
        // naturally becomes stale as time passes offline. Locally promoted cards
        // must therefore be allowed to raise the count without waiting for sync.
        let reviewRemaining = max(
            overview.map { max(0, $0.dueCount) } ?? 0,
            loadedReviewRemaining
        )

        return StudySessionCounts(
            failedDue: max(authoritativeFailedDueCount, loadedFailedDueCardIDs.count),
            reviewRemaining: reviewRemaining,
            newRemaining: newRemaining
        )
    }
}

/// Partition the loaded review page once when it changes. The overview covers the unloaded pages.
struct LoadedStudyReviewQueue {
    private(set) var reviewIDs = Set<String>()
    private var ordinary = Set<String>()
    private var newCards = Set<String>()
    private var failed = Set<String>()

    init(_ cards: [StudyCard] = []) {
        for card in cards {
            reviewIDs.insert(card.reviewCardID.lowercased())
            if card.state.failedAt != nil {
                failed.insert(card.id)
            } else if card.state.queueState == "new" {
                newCards.insert(card.id)
            } else {
                ordinary.insert(card.id)
            }
        }
    }

    func counts(overview: StudyOverview?, newlyFailed: Set<String>, retained: Set<String>,
                resolved: Set<String>) -> (failed: Int, remaining: Int) {
        let pendingFailures = newlyFailed
        let loadedRetries = failed.subtracting(resolved)
        // The outbox adjusts a stale overview; it does not define this session’s red count.
        let serverDueRetries = max(0, (overview?.failedDueCount ?? 0) - retained.union(resolved).count)
        let dueRetries = max(loadedRetries.count, serverDueRetries)
        let historicalRetries = max(0, dueRetries - loadedRetries.intersection(pendingFailures).count)
        let due = max(ordinary.subtracting(pendingFailures).count, overview?.dueCount ?? 0)
        return (pendingFailures.count, due + historicalRetries + newCards.subtracting(pendingFailures).count)
    }
}

struct StudyReviewHistory {
    private(set) var revision = UUID()
    var records: [StudySessionReviewRecord] = [] {
        didSet { revision = UUID() }
    }
}

/// Rebuild the partition only on the next read after the loaded page changes.
/// Playback, accessibility, and grading animations can then read the same totals in constant time.
@MainActor
struct StudyReviewQueueCache {
    private var loaded: LoadedStudyReviewQueue?
    private var totals: (failed: Int, remaining: Int)?
    private var progressSnapshot: (revision: UUID, outstanding: Int, value: StudyCardProgress)?

    mutating func invalidate(pageChanged: Bool = false) {
        totals = nil
        progressSnapshot = nil
        if pageChanged { loaded = nil }
    }

    mutating func progress(history: StudyReviewHistory, cards: [StudyCard], outstanding: Int) -> StudyCardProgress {
        if let snapshot = progressSnapshot, snapshot.revision == history.revision,
           snapshot.outstanding == outstanding { return snapshot.value }
        var passed = Set<String>()
        for record in history.records {
            let id = record.cardBefore.reviewCardID.lowercased()
            if record.rating == .again { passed.remove(id) } else { passed.insert(id) }
        }
        let page = loaded ?? LoadedStudyReviewQueue(cards)
        loaded = page
        let value = StudyCardProgress.review(reviewed: passed, queued: page.reviewIDs, due: outstanding)
        progressSnapshot = (history.revision, outstanding, value)
        return value
    }

    mutating func counts(indexPage: () -> LoadedStudyReviewQueue, overview: StudyOverview?, newlyFailed: Set<String>,
                retained: Set<String>, resolved: Set<String>) -> (failed: Int, remaining: Int) {
        if let totals { return totals }
        let page = loaded ?? indexPage()
        loaded = page
        let result = page.counts(overview: overview, newlyFailed: newlyFailed, retained: retained, resolved: resolved)
        totals = result
        return result
    }
}
