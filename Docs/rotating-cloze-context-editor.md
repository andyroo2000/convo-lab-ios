# Native context editor

Converted cards open Manage contexts from the card editor. The screen provides an exact-occurrence sentence blank, editable furigana and translation, optional cue/alternatives, voice and pronunciation selection, context-scoped generation, front/answer previews, and publication/disable/remove/repair controls. Use an existing card requires a same-sense confirmation and a separate full-sentence audio confirmation; copying preserves the source schedule.

Local drafts are saved atomically as text changes. An unresolved mutation or generation locks editing and retains its original payload/identity. Lost generation requests can be retried without saving another draft. Version conflicts preserve local content until the user explicitly reloads the server version. Damaged draft recovery moves the original file to a retained recovery copy before starting a new document. Account activation guards wrap asynchronous responses.

Opening a context or source results persists an ungraded preview exposure before displaying it. Playing audio persists an actual-time audio exposure before starting the player; media downloads do not count. These passive events use the existing offline lease/outbox and do not select a review context, advance rotation, grade, or introduce a word. Published changes invalidate local readiness until canonical refresh. Missing audio does not prevent text editing or previews.

Validation: 16 focused authoring, editor, and outbox tests passed (15-test suite plus the final six editor tests including the added lost-generation case). The full app compiled for the simulator. CodeScene reviewed all 11 changed source/test files with no findings. Full simulator CI runs on the PR.
