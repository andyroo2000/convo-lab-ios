# Converting existing cards

Study → Convert existing cards selects one word, reading, and meaning. Choose an
existing cloze as the production schedule; other clozes become rotating contexts.
Recognition cards default to independent comprehension and can explicitly become
listening, meaning, or targeted reading practice.

Every context requires one blank, full-sentence audio, a complete reading and a
translation. The preview preserves canonical source IDs and revisions, displays
the retained schedule, and confirms that all selected cards have the same sense.
Existing learning paths must be selected completely; the API validates membership.

An account-bound atomic file saves immutable choices before preview and an
immutable actual-time exposure receipt before apply. Interrupted submissions
retry the same identities. The receipt remains until canonical converted cards
download. Unknown outcomes cannot be discarded. An unapplied plan confirmed
after a definite rejection can be replaced. Damaged storage requires explicit
backup/recovery.

Conversion keeps source cards, FSRS state, review history, book and chapter
membership, priority and manual suspension. Duplicate production schedules are
suppressed by the word policy; they are not deleted. Preview exposure is recorded
atomically with conversion and delays related reviews.

Validation: focused simulator conversion tests cover Unicode scalar blanks,
revision zero, protected recognition defaults, invalid choices, durable retry,
account isolation, stale rejection, canonical-download failure, and recovery.
