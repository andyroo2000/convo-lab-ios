# Native rotating cloze protocol foundation

The transport models mirror prepared bundles and per-phase receipts from the offline API. Each frozen prompt includes its exact context, revision, full StudyCard presentation, lease, and attempt identity. ClozeRotation uses the server's SHA-256 ordering and boundary-repeat rule.

ClozeLocalStorage stores one account-scoped atomic document. A prompt and its pending exposure must be committed together before display; reveal and grade likewise persist before the view advances. Decode failure blocks activation rather than replacing queued work with an empty document.

ClozeOfflineOutbox coalesces concurrent flushes, keeps receipt identities stable, and isolates activation generations and authorization tokens. Acknowledgements remain queued until the caller consumes canonical sync, including tombstones and corrected card schedules. A canonical-sync failure is not treated as rejection of the uploaded event. Permanent 400/404/409/422 responses preserve the rejected attempt's pending phases; 429 and transport failures remain retryable. New phases appended during a drain are included.

This foundation has no user-facing entry point yet. The next native slice owns bundle preparation, per-context media caching, local eligibility and exposure tracking, review/context-editor UI, and lifecycle synchronization. Shared queue/new-card reservation integration and recovery/retention policy must land before Quartet migration. There is no feature flag.
