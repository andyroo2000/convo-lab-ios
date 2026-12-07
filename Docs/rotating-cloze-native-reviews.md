# Native rotating reviews

The review session and overview advertise `rotating_cloze_offline_v1`. Rotating
cards render a frozen context using the existing card presentation and furigana
components. Ordinary grading, autoplay, and undo do not act on that display.
Lessons and offline reserve do not advertise the capability in this slice.

The account-owned coordinator prepares an immutable bundle. Display, reveal,
playback, and grading commit to its durable file outbox before the UI advances.
Only a non-practice grade increments completion; ordinary review batches never
receive the grade. A restart restores the same sentence and revealed face.
Audio resolves the frozen face's media and persists its exposure before playback.
Missing audio leaves text review usable.

Canonical sync is consumed before acknowledging each uploaded event. A primed
review invalidates its optimistic projection and session completion. Once all
pending work for a family is acknowledged, its next preparation refreshes policy
and eligibility. Closing a review retains its exposure receipts and excludes the
family for the rest of the session without counting it as completed.

The remaining client slices cover offline reserve/media preparation, lesson
previews, local queue counts and policy transitions, the context editor and issue
action, and canonical undo. This PR does not convert learner cards.
