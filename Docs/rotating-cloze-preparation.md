# Native cloze preparation

The coordinator prepares immutable server bundles and authorizes new-card introductions. Preparation IDs and introduction reservation IDs are persisted before network calls, use canonical lowercase ULIDs, and survive retry/relaunch. Preparing or reserving does not create an exposure, consume a context, or introduce a card.

An active frozen prompt or pending upload keeps its original lease. Otherwise expired, invalidated, or pre-evidence bundles are refreshed. A local attempt that starts while preparation awaits the network prevents adoption of that now-stale snapshot; the next preparation uses a fresh identity. New-card reservation times are written only after the server returns matching reservation/card/lease identities.

Account generations reject responses from a previous activation, even if the user later returns to the same account. Explicit recovery preserves the old account directory, cancels in-flight preparation, and clears the recovery message only after activation succeeds.

The study-screen adapter, canonical synchronization callback, and background prefetch integration follow. This coordinator does not advertise queue capability or replace normal review paths by itself.

Permanent preparation rejections clear the pending identity; permanent introduction rejections also invalidate the bundle so the next preparation refreshes it. Bundle replacement prunes orphaned reservation intents. Authentication, throttling, transport failures and malformed responses retain identity because the server may have committed. Each retry captures the current access token; APIClient does not refresh tokens internally.

Overlapping preparation reuses an already-adopted bundle without overwriting its local progress. Reservation responses must still belong to the current, unexpired bundle and match its expiration. A recovery-required error is distinct from account cancellation.
