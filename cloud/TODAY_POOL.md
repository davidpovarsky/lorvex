# Cloud Today task pool

## Change

The existing cloud `get_today` read now follows the task membership and ordering
used by the original native Today pool for ordinary canonical task payloads.
The change is confined to the `get_today` branch of `cloud/tools.mjs`.

The former read required an exact planned-date or due-date match. It omitted
undated started work, overdue tasks, and missed planned days. It could include
`someday` tasks and tasks hidden until a future day. Its order came from the
cloud collection's `changed DESC` storage order.

The original Hanlin `get_today` handler calls `core.loadToday()`.
`SwiftLorvexCoreService.loadTodaySnapshot` reads
`TaskRepo.Read.getTodayPoolTasks`; it does not use the overview's capped
priority slice.

## Original membership and order

Only nonarchived `open` and `in_progress` tasks belong to this pool.
The existing account-scoped task read still supplies the rows.

| Rule | Original behavior |
| --- | --- |
| Started task | Included independently of dates and availability |
| Overdue task | A due date strictly before the logical day includes the task, even if availability is in the future |
| Planned or due work | `COALESCE(planned_date, due_date)` must be on or before the logical day; the due date must be absent or not yet past |
| Availability | That planned/due arm requires no availability date, or an availability date already reached |
| Undated open backlog | Excluded |
| Future planned date with a due date today | Excluded: the explicit planned date remains the action date |
| Blocked task | Remains in the pool; this read does not remove tasks with dependencies |
| Someday, completed, cancelled, archived | Excluded |

Started tasks sort first. Within that partition the original order is:

1. Raw task priority ascending, with absent priority using the original generated-column value `4`.
2. Due date ascending, with null dates last.
3. Canonical task ID ascending as the deterministic tie breaker.

The comparison occurs before the existing public task formatter. The formatter's
preexisting handling of a null priority is unchanged. Canonical task IDs are UUID
strings and canonical dates use the original fixed-width civil-date encoding;
this change does not add a decoder or validator for arbitrary sync payloads.

### Source authority

The source-bound evidence retains these original authorities:

- `apps/apple/Sources/LorvexHanlinAgent/LorvexHanlinHost.swift`
- `apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+TaskReads.swift`
- `apps/apple/core/Sources/LorvexStore/TaskRepoRead.swift`
- `apps/apple/core/Sources/LorvexStore/TaskReadBuckets.swift`
- `apps/apple/core/Sources/LorvexStore/TaskRow.swift`
- `apps/apple/core/Sources/LorvexDomain/NamingStatus.swift`
- `schema/schema.sql`, whose generated `priority_effective` column is `COALESCE(priority, 4)`

The logical-day helper is unchanged. It already reads the original timezone
preference before the account fallback. No day-rollover rule was introduced.

## Verification

The six focused tests in `cloud/today-pool.test.mjs` call the actual local HTTP
MCP endpoint with synthetic accounts and the original CloudStore. They compare
membership and order with the original predicate/order executed in an independent
SQLite reference table. This is SQL-contract evidence; it is not a compiled Swift
or physical-device acceptance run.

The initial original-source run contained four genuine membership/order failures,
one passing empty-state control, and one fixture-only failure: the new reminder
fixture used `remind_at` instead of the original required `reminder_at` field.
The original log and exact source are retained. Only that fixture key was corrected,
with no assertion or product change; the affected rich-content/isolation control
then passed on the original product. These are separate original runs, not a
relabeled clean six-case baseline.

The final six-case run passed with no skip or cancellation. It covers:

- Twenty-two named status, date-precedence, availability and archive cases.
- Started-first order, raw null priority, null-last due dates and stable ID ties.
- A later body edit preserving the same native ordering keys.
- Rich-document and reminder summary flags, dependency membership and same-ID
  foreign-account isolation, with exact stored component bytes retained.
- A timezone preference crossing the UTC day boundary.
- All 501 tasks returned without a cap and with at most five collection reads.
- The empty response shape.

Every Today call checks all persisted tables, the SQLite change counter and the
in-memory HLC state before and after the read. No read writes an entity, receipt,
audit record, preference, authentication row or clock. The 501-row case is a
functional completeness/batching check, not a load benchmark or latency claim.

## Preserved behavior and remaining work

The tool schema, authorization, account lookup, timezone helper, relationship
hydration, rich-content formatter and other tools remain byte-identical.
The public fields remain `summary`, `briefing`, `logicalDay` and `tasks`.

Two native response differences remain open and are outside this repair:
the native headline counts actionable tasks across the workspace, and the native
briefing reads `DailyBriefingRepo` / `daily_briefings`. The cloud keeps its existing
selected-task count wording and null briefing.

No migration, arbitrary future-schema acceptance, malformed-payload validation,
native UI result, deployment, personal account connection or TestFlight release
is established by this change.
