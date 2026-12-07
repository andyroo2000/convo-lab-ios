# Offline rotating review preparation

The offline reserve now advertises the rotating-cloze capability. Preparation
caches each selected family's immutable bundle and all published context media,
and reserves new-card introductions through the existing server authorization.
No prompt, reveal, audio exposure, grade, or rotation advance is recorded by
preparation. Missing cached audio affects media readiness, not text eligibility.

Local review activation uses the bundle's policy availability, projected FSRS due
date, and sibling/preview exposure window. It keeps the scheduled due date intact,
prefers production on a due-time tie, and selects one eligible card per family.
Expired and invalidated bundles cannot begin new offline reviews. An already
frozen prompt remains available to resume or explicitly close.

Immutable bundles are cached in memory for the active account and cleared on
account changes. Counts use SQL counts instead of materializing every prepared
record. Each queue calculation loads a family's bundle once. Media readiness checks each
family once and updates local prepared flags with one query. Unprepared or expired
families are excluded from the offline-ready count. Server-selected online cards
can still prepare a bundle when they enter the review screen.

Reserve metadata is published and due activation scheduled before network family
preparation, then scheduled again after preparation. A failed family does not
stop the others; the sync result reports the failure and the existing bounded
sync retry path retries preparation. SQLite readiness failures surface as storage
errors. A slightly future-issued bundle can be counted as prepared, but cannot
display a new prompt until its issued time. Expired bundles require an online
reserve refresh; time alone cannot renew server authorization while offline.

Lessons, local policy unlock/retirement projection, issue reporting, and the
native context editor remain separate slices. This change does not migrate cards.
