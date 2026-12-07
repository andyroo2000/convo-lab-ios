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

Each queue calculation loads a family's bundle once. Media readiness checks each
family once and updates local prepared flags with one query. Unprepared or expired
families are excluded from the offline-ready count. Server-selected online cards
can still prepare a bundle when they enter the review screen.

Lessons, local policy unlock/retirement projection, issue reporting, and the
native context editor remain separate slices. This change does not migrate cards.
