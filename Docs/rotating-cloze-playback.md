# Native cloze audio receipts

Playback receipts are persisted in the account's atomic cloze snapshot before starting the player. They use the frozen prompt/answer audio, canonical millisecond timestamps, and a distinct stable ID for every playback. Prefetching and downloading do not create playback receipts.

Local playback extends sibling separation using the parent attempt's exposure kind. It does not prime that same review. Receipts survive relaunch, retain their lease, prevent bundle replacement, and reject identity changes. Old snapshots decode with an empty playback queue.

The shared flush sends parent review phases before their playback receipts. It retains playback until the server acknowledgement and canonical sync callback both succeed. Permanent failures remain available for explicit retry/recovery; a rejected parent blocks its dependent playback. Account-generation checks prevent a late response from removing another account's work. Playback acknowledgements do not overwrite the parent's grading outcome.

The study-screen audio controls will call `recordPlayback` immediately before invoking the player. This slice supplies storage and upload behavior; it does not yet advertise queue capability or modify ordinary card playback.
