# Native rotating-cloze lessons

The shared lesson loader now advertises offline rotating-cloze capability for
global, pile and tutor-cohort lessons. Pile counts use the same capability.
Preparing a lesson reserves each new family in the selected scope and caches
every published context's media without recording exposure or introducing cards.

First look presents ordinary cards and rotating examples on one study sheet.
Teaching opens a durable lesson attempt and reveals its frozen sentence. Moving
forward waits for that reveal. The quiz resumes the same attempt and locally
hides the answer until the learner requests it; grading before this quiz reveal
is rejected. Its single initial grade introduces the card but supplies no
independent production evidence. Again schedules relearning through reviews and
also moves the missed card behind the remaining lesson cards. Each retry hides
the answer and uses a fresh practice attempt for the same example. Practice
exposures sync without a second scheduled grade or rotation advance. Repeated
misses stay in the batch until the learner passes or leaves the lesson.

Teaching and quiz audio use the existing durable playback receipts. The ordinary
anchor-card audio path is not used for rotating contexts. Account checks, stable
reservation identities and frozen attempts survive retries and relaunch.

Passive sync, canonical checkpoint recovery and cloze recovery preserve the
selected lesson batch instead of restoring the suspended review queue.

This slice depends on learning-os #1258 and #1259. It introduces no feature flag.
