# Rotating-cloze card routing

Study cards persist `clozeTargetId` and `requiredReviewCapability` through cached payloads, review projections, identity replacement, edits, sync acknowledgments, and manual scheduling actions. Either field requires a frozen cloze attempt; a capability-only payload must not fall through to an ordinary card renderer.

Missing fields from older/lean responses retain known local routing metadata during reconciliation. Explicit nulls clear it. This follows the existing progression field-presence contract. Unknown capability strings remain detectable rather than silently enabling the ordinary review path.

The shared schedule-preservation helper keeps pending local scheduling state while accepting authoritative content and routing fields. This slice supplies routing data; the native attempt renderer and capability advertisement follow separately.
