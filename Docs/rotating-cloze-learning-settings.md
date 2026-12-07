# Native rotating-cloze learning settings

Converted cards expose Learning settings beside Manage contexts. The form controls the path, first-success/Guru/Master unlock threshold, recognition replacement and global keep overrides, 24–168-hour sibling separation, and feature-owned suppression. Reading remains optional and targeted, with WaniKani and native reading covering most practice.

Sibling details are fetched in batches of 50 only on deliberate request. The screen records a durable family preview before exposing target or sibling text. Production anchors are excluded from sibling controls; duplicate production roles remain fixed, while Keep practising restores an individual card without changing its role or history.

Saves capture the account token and expected policy version. Local readiness is invalidated before the request, including lost responses. Errors retain the edited settings for retry; replacing them with server settings requires an explicit reload. Account activation guards prevent responses from an earlier account from publishing state.

Validation: five focused tests passed, covering compatibility defaults, overrides, lost-response retry and readiness invalidation, response identity/account guards, missing siblings, and preview-before-display. The full app compiled for the simulator. CodeScene reviewed all six source/test files with no findings.
