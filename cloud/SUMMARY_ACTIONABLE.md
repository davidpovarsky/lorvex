# Actionable counts in the cloud summary

## Behavior

The `open` field now excludes a represented `someday` task when the current account-scoped envelope still matches its captured ID and version and uses a supported schema (1 through 5). This follows the original task status definition: `open` and `in_progress` are actionable; `someday` is not.

The change is confined to `CloudStore.summary`. Both MCP `get_summary` and the existing `GET /cloud/v1/dashboard` route use that method. The earlier planning shorthand `/api/summary` was corrected before the fixture was frozen.

The original archive filter, `totalMatching`, `sampleSize`, `partial`, `completed`, `byStatus` and `byPriority` behavior is preserved. Rich content, stored task bytes, account separation, receipts, audit rows and HLC state are unchanged by these reads.

## Compatibility boundary

The cloud reader still returns the current cloud projection. Unknown or missing statuses, opaque future schema rows and a row whose stored version changes after the task collection was read retain their original nonterminal-count behavior. The next invocation reads the new state. This is a compatibility policy, not a claim that arbitrary or future payloads have been materialized by the native engine.

At most one extra metadata query is made for an invocation, and none is needed when the represented unarchived collection contains no `someday` row. The query is scoped by account, entity kind, operation and supported schema; it does not parse or normalize payloads or perform per-task lookups.

Cloud summaries retain their existing whole-account totals. The native Hanlin summary's separate 200-row sample boundary is not changed or claimed equivalent. This change does not add native hydration, historical migration, a new status validator or a general latency guarantee.

## Original authority

Native Hanlin `get_summary` counts `LorvexTask.Status.isActionable`. That model delegates to the original domain `TaskStatus.isActionable`, which accepts only `open` and `in_progress`. The original task repository count SQL uses those two statuses and excludes archived tasks. The controlled HTTP fixtures use that SQL as an independent current-row oracle.

The cloud's original `list` method supplies the envelope ID and version, so matching the metadata version does not rely on an optional payload field. Authentication and both HTTP caller paths are unchanged.

## Verification

The same frozen eight-case HTTP fixture ran against original and candidate source:

| Gate | Result |
| --- | --- |
| Original focused fixture | 8 failed, 0 passed |
| Candidate focused fixture | 8 passed |
| Original archive/read control on the candidate | 1 passed |
| Final affected gate | 9 passed, no skipped or cancelled cases |

All eight original failures concern the same missing exclusion for supported current `someday` rows. They do not represent eight distinct defects. Assertions after each first failure are not credited to that original run.

The final gate covers schemas 1–5, all five known statuses, archived/deleted/foreign rows, future and unknown compatibility, same-ID cross-account isolation, a real version interleaving and next-call refresh, more than 200 tasks, rich bytes, both HTTP wrappers, rejected unauthenticated reads, bounded query counts and complete read-side-effect snapshots. The separately selected original control confirms that archived tasks remain readable by ID and excluded from ordinary task views.

The original raw log digest is `a0d296651c3bf1a1a5b193ce2c854a248c7e700fdd7043c61fdeeb79118c548c`. The final nine-case raw log digest is `3aac929c34dfc231ad5a237520f0122491aedeade7add277fd8356fd8c86d561`. Product and fixture bytes were unchanged during each execution; all owned Node processes closed without cleanup signals.

The unexecuted first fixture draft is retained separately. Its pre-execution correction removed an unused snapshot alias and made the query-budget comparison route-specific, reflecting the different original authentication reads. No runtime failure, weakened semantic assertion or repeated functional gate is attributed to that draft.

No native helper, native build, device test or performance benchmark was run for this summary change.
