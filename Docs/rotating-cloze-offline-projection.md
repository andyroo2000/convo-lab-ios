# Native offline attempt projection

Prepared bundles remain immutable. Mutable local progress is stored separately by lease ID: projected card schedules, the remaining context cycle, production success evidence, latest family exposures, last graded contexts, and introduction reservation times.

Begin selects a context without consuming it, then atomically persists the frozen prompt and its exposure receipt before returning anything for display. Relaunch resumes that same attempt. Reveal appends a new immutable phase identity; repeated reveal returns the existing phase. Grade commits the schedule, context consumption, and upload receipt together. Same-day learning/relearning repeats the prior context. Practice records exposure but never advances scheduling or rotation.

The projection extends the server's first-success-per-day production run. A lapse clears that run. Two independent days and contexts remove the existing seven-day cap; a single usable context has no diversity cap. Capping changes only due time and scheduled days, preserving FSRS stability, difficulty, and other scheduler fields. Sibling separation requires both elapsed hours and the next local study day.

New cards need a server reservation timestamp no later than display. Expired bundles, unavailable cards, missing production evidence, or projections invalidated by canonical reconciliation cannot start a scheduled attempt. Permanent upload rejections preserve queued events and mark local progress for refresh. Canonical sync still precedes acknowledgement removal.

This slice supplies the durable local state machine. The study-screen adapter, network preparation/reservation orchestration, local policy unlock projection, audio activity integration, and context editing are follow-up work before advertising native rotating-cloze queue support.
