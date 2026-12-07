# Durable example reports

“Problem with this example” lives in the rotating review overflow menu. Reporting persists an account-owned receipt before closing the example, skips grading, and removes the family from the current session. Its local lease needs a canonical refresh before another review.

The outbox uploads parent attempt phases, audio receipts, then reports. Reports retain their original timestamp and identity across relaunch, retry, and account changes. They are removed only after a matching server acknowledgment and canonical reconciliation. Permanent rejections remain available to the existing recovery flow. Pending reports pin their lease and do not overwrite the parent attempt outcome.

The API suppresses only the frozen published revision; a newer repaired example remains usable. Reports never create a grade, independent retrieval evidence, or a rotation step. Existing snapshots without a reports field remain readable.

Validation: 18 focused report, playback, outbox, and lesson-flow tests passed. API contract: learning-os PR #1260.
