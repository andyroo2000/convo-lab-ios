# Durable cloze review undo

Converted reviews now use the review session's existing Undo control, including from completion. The undo receipt is persisted before upload and survives relaunch. Its parent review phases upload first; the server still decides whether this is the latest undoable grade.

A queued undo keeps the family unavailable until canonical state has been pulled. Offline undo shows a waiting message; it does not guess an FSRS rollback. Successful reconciliation removes the grade from session completion/history. Exposure and rotation are retained, so undo cannot immediately prime an independent retry.

Lost responses retry the same review ID. Only the endpoint-specific “Study review not found.” 404 is accepted after a successful deletion; canonical refresh still runs before removing the receipt. Permanent rejections remain visible and retryable. Receipt identity cannot change, and account/token guards follow the rest of the cloze outbox.

Validation: seven focused undo tests cover persistence, phase ordering, canonical refresh failure, lost responses, not-latest rejection, immutable identity, acknowledgement ownership, and missing-progress/open-prompt safeguards. Existing report and playback tests also pass. The backend companion preserves later manual suspension, due edits, and resets when removing a converted grade.

The Study screen shows pending and rejected cloze activity even when no words can enter a review session. Retry clears durable rejection markers before uploading again; recovery explicitly confirms preserving a backup and loading canonical schedules. Matching reveal undo entries are removed after a cloze undo, preventing a stale no-op shake.
