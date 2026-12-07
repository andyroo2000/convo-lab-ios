# Native context authoring contracts

Context content stays separate from the canonical schedule card. Typed models cover draft/published revisions, source provenance, Unicode-scalar blank positions, full-sentence audio, and context-scoped generation jobs.

The context repository captures the editor's authentication token and validates returned target/context/job identities. Its caller must also validate the active account after each asynchronous operation. Generation identifiers and pending editor mutations are persisted with the local draft so retries can retain identity.

Draft storage uses separate account/target files, atomic protected writes, and preserves unreadable documents as errors. It never replaces corruption with an empty document. A draft save cannot cross target ownership. UI integration follows separately.

Validation: four focused tests cover repeated targets, supplementary Unicode and combining marks, bounded offsets, local relaunch/account isolation, damaged-file preservation, and authenticated API field mapping/response identity checks. CodeScene reviewed all five source/test files with no findings.
