# Native cloze preparation

The coordinator prepares immutable server bundles and authorizes new-card introductions. Preparation IDs and introduction reservation IDs are persisted before network calls, use canonical lowercase ULIDs, and survive retry/relaunch. Preparing or reserving does not create an exposure, consume a context, or introduce a card.

An active frozen prompt or pending upload keeps its original lease. Otherwise expired, invalidated, or pre-evidence bundles are refreshed. A local attempt that starts while preparation awaits the network prevents adoption of that now-stale snapshot; the next preparation uses a fresh identity. New-card reservation times are written only after the server returns matching reservation/card/lease identities.

Account generations reject responses from a previous activation, even if the user later returns to the same account. Explicit recovery preserves the old account directory, cancels in-flight preparation, and clears the recovery message only after activation succeeds.

The study-screen adapter, canonical synchronization callback, and background prefetch integration follow. This coordinator does not advertise queue capability or replace normal review paths by itself.
