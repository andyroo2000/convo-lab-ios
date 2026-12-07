# Native rotating cloze protocol foundation

The transport models mirror prepared bundles and per-phase receipts from the offline API. Each frozen prompt includes its exact context, revision, full StudyCard presentation, lease, and attempt identity. ClozeRotation uses the server's SHA-256 ordering and boundary-repeat rule.

ClozeLocalStorage stores one account-scoped atomic document. A prompt and its pending exposure must be committed together before display; reveal and grade likewise persist before the view advances. Decode failure blocks activation rather than replacing queued work with an empty document.

ClozeOfflineOutbox coalesces concurrent flushes, keeps receipt identities stable, and isolates activation generations and authorization tokens. Acknowledgements remain queued until the caller consumes canonical sync, including tombstones and corrected card schedules. A canonical-sync failure is not treated as rejection of the uploaded event. Permanent 400/404/409/422 responses preserve the rejected attempt's pending phases; 429 and transport failures remain retryable. New phases appended during a drain are included.

This foundation has no user-facing entry point yet. The next native slice owns bundle preparation, per-context media caching, local eligibility and exposure tracking, review/context-editor UI, and lifecycle synchronization. Shared queue/new-card reservation integration and recovery/retention policy must land before Quartet migration. There is no feature flag.

Every prompt/reveal/grade phase has a distinct receipt ID; only transport retries reuse it. The shared attempt ID identifies the frozen prompt. Local validation rejects duplicate or changed queued receipt payloads, so acknowledging one phase cannot erase a newer phase. Rejected attempts can be explicitly requeued without changing those identities. The outbox is explicitly MainActor-isolated.

Bundle files and bounded acknowledgements are implemented below. The UI slice must expose the preserved-file recovery action before broad rollout. Application Support backup is intentional for pending work; server receipt idempotency makes restoration safe. Capturing the authorization token for one drain intentionally prioritizes account isolation; an expired token stops the drain and leaves the rest queued for a later authenticated retry.

## Bundle cache and recovery

Immutable prepared leases now live in separate account-scoped files, keyed by a SHA-256 digest of the lease ID. The small session document stores lease references, frozen current prompts, pending receipts, and bounded acknowledgements. Writing the same bundle is idempotent; changing its contents under the same ID is rejected. Refreshing a target preserves any older bundle referenced by a prompt or pending upload, and prunes other unreferenced bundle files only after committing the new reference.

Acknowledgement history retains the most recent 100 acknowledgements by recorded time plus every attempt still referenced by a prompt or upload. Pending receipts are never trimmed. An explicit recovery operation moves the entire damaged account directory to a uniquely named preserved directory before creating an empty account state; it does not silently overwrite or delete the unreadable work. Account removal only removes that account's active data. The forthcoming recovery UI must explain that preserved pending work may need repair/replay rather than imply that starting fresh uploaded it.

Earlier embedded-lease sessions migrate before activation while preserving pending receipts. Damaged bundle files are preserved under a unique recovery filename and may then be downloaded again; valid immutable bundles still reject changed content. Cache pruning is best-effort after the durable reference commit. A failed recovery-directory move leaves the active account unchanged.

Read/I/O errors leave bundle files in place for retry; only decoded-content failures can trigger preserved-file repair. Recovering a different account never changes the active account. A legacy receipt may refer to a bundle no longer present in the old latest-per-target dictionary: its complete event remains uploadable without that bundle. The UI must re-fetch the original lease before starting additional offline phases that require it, and show unavailable/retry instead of discarding the receipt. Legacy acknowledgements have no recoverable arrival order and are explicitly treated as oldest; only newly recorded acknowledgements claim recency ordering.
