# Native rotating cloze protocol foundation

The transport models mirror prepared bundles and per-phase receipts from the offline API. Each frozen prompt includes its exact context, revision, full StudyCard presentation, lease, and attempt identity. ClozeRotation uses the server's SHA-256 ordering and boundary-repeat rule.

ClozeLocalStorage stores one account-scoped atomic document. A prompt and its pending exposure must be committed together before display; reveal and grade likewise persist before the view advances. Decode failure blocks activation rather than replacing queued work with an empty document.

ClozeOfflineOutbox coalesces concurrent flushes, keeps receipt identities stable, and isolates activation generations and authorization tokens. Acknowledgements remain queued until the caller consumes canonical sync, including tombstones and corrected card schedules. A canonical-sync failure is not treated as rejection of the uploaded event. Permanent 400/404/409/422 responses preserve the rejected attempt's pending phases; 429 and transport failures remain retryable. New phases appended during a drain are included.

This foundation has no user-facing entry point yet. The next native slice owns bundle preparation, per-context media caching, local eligibility and exposure tracking, review/context-editor UI, and lifecycle synchronization. Shared queue/new-card reservation integration and recovery/retention policy must land before Quartet migration. There is no feature flag.

Every prompt/reveal/grade phase has a distinct receipt ID; only transport retries reuse it. The shared attempt ID identifies the frozen prompt. Local validation rejects duplicate or changed queued receipt payloads, so acknowledging one phase cannot erase a newer phase. Rejected attempts can be explicitly requeued without changing those identities. The outbox is explicitly MainActor-isolated.

The UI/cache slice must separate immutable bundle files from the frequently written prompt/outbox state, bound acknowledged outcomes, and provide a preserved-file recovery action for corrupted storage before broad rollout. Application Support backup is intentional for pending work; server receipt idempotency makes restoration safe. Capturing the authorization token for one drain intentionally prioritizes account isolation; an expired token stops the drain and leaves the rest queued for a later authenticated retry.
