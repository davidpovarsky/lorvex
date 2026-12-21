# Lorvex cloud list_tasks: original priority/due ordering

## Result and scope

`list_tasks` now applies the original native list ordering before the existing
pagination step. Changing a task's body alone no longer moves it across offset
page boundaries when its priority, due date and ID are unchanged.

The change is limited to the `list_tasks` branch in `cloud/tools.mjs`, the focused
`cloud/list-task-order.test.mjs` fixture and this document. Base:
`9b937461e2dda6441d7ab6accac21e6d6d6cac99`. The shared filter, hydration, formatter
and pagination implementations are unchanged. `search_tasks`, `get_today`, the
summary and briefing paths retain their existing behavior.

## Original authority

The original call chain is:

- `apps/apple/Sources/LorvexHanlinAgent/LorvexHanlinHost.swift`: `list_tasks` calls
  `core.listTasks` with the existing status, list, priority, text and page arguments.
- `apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+TaskQueries.swift`:
  the service creates the original `TaskRepo.ListTasksQuery` without overriding its
  sort defaults.
- `apps/apple/core/Sources/LorvexStore/TaskRepoReadList.swift`: the query defaults
  to `priorityDue` ascending. Its SQL uses
  `NULLIF(priority_effective, 4) ASC NULLS LAST, due_date ASC NULLS LAST, id ASC`.
- `schema/schema.sql`: `priority_effective` is generated as `COALESCE(priority,4)`.

The comparator uses the stored nullable priority before public formatting:

| Key | Original ordering |
|---|---|
| Priority | Numeric priority ascending; the generated default 4 becomes NULL and sorts last. |
| Due date | Ascending civil date; a missing date sorts last within the priority group. |
| ID | Ascending canonical task ID breaks ties. |

The public formatter still presents its existing default priority of 2 for a null
stored priority. That display default is not substituted into the ordering key.
Unlike the separate Today pool order, this list order has no started-task boost.

## Reproduced behavior

The original `CloudStore.list` returns account-scoped upserts in `changed DESC`
order. The original cloud `list_tasks` filtered and paginated that sequence without
applying the native list order. A normal HTTP body edit changed the storage
modification time and therefore moved the edited task to a different page, despite
leaving every native ordering key unchanged.

The focused test starts the real local cloud HTTP server and original SQLite
store with synthetic accounts. Its independent reference database executes the
original SQL ordering against ordinary task fixtures. It is an original SQL
reference, not a compiled Swift decoder or physical-device acceptance claim.

The original five-case run had four genuine output failures and one passing
`search_tasks` compatibility control. The body-edit case recorded page IDs
`[4,3]` before the edit and `[2,4]` after it. The other failures covered the native
priority/due/ID order, ordering after existing filters, and selecting the correct
rich task at a page offset. The rich-task failure was incorrect selection rather
than damaged stored content. No setup or fixture correction was needed.

On the candidate, the identical test source passed all five cases. The body-only
edit retained page IDs `[1,2]`; a deliberate priority change still changed the
order according to the original SQL reference.

## Actual verification

| Phase | Result | Source |
|---|---|---|
| Original HTTP RED | 5 tests: 4 failed, 1 passed; zero skipped or cancelled | Original tools `77cfff96` |
| Candidate HTTP GREEN | 5 tests passed; zero skipped or cancelled | Candidate tools `b110055f` |

The unchanged test SHA-256 is
`8f380020afdc7912be4f3552b6069cdee89dad6074c6b2c1ed64700b328565ab`.
The candidate finished at 2026-12-04 15:28:45 UTC with exit 0. The recorded Node
child was reaped normally and no cleanup signal was required. All 49 captured
Node source hashes were unchanged during that run. No native helper, compiler,
load benchmark or previously accepted full suite was executed.

The five cases cover priority and due-date null handling, deterministic ID ties,
no started-task boost, offset pagination, a body-only edit, a priority edit,
empty final pages, seven existing filter combinations and `totalMatching`.
They also retain the current constant relationship-read bound, authored Hebrew,
Arabic, CJK and valid emoji bytes, rich document/component state, reminders,
tags, dependencies and same-ID foreign-account isolation. Every read compares all
ten stored tables, receipts, audit, in-memory HLC fields and SQLite change count
before and after the request. The existing `search_tasks` changed-order path has
its own passing control in the same fixture.

## Evidence

Evidence root:
`/mnt/development/projects/evidence/lorvex-list-task-order-ffe07f-20261204`.

| Item | SHA-256 |
|---|---|
| Original tools | `77cfff96d81bcb10ad447768825f360343869244898ea856abee91f4304b4ba6` |
| Candidate tools | `b110055ff28eee06002b2d266d27be2784d2cdb692b5a8f8b1b360c4c67ab3cc` |
| Original RED raw TAP | `120c0c8ce16f2842549f621ff559c0991fdab0e71058d86d1033e86ef8bf9ddd` |
| Candidate GREEN raw TAP | `423dca1fdea92c9a31da7af8c0063ab4b66e8432cca047e998410f932d9b211a` |
| Exact product edit proof | `894355e22b2a548b9bcf5fd62a996a172b2bdc182342e02c8a5bc9bee18e4161` |

`allocation.json` binds the fresh ownership/Asana/Heartbeat/Git checks and eight
original authorities. `product-edit-proof.json` proves that removing the one
17-line comparator insertion restores the exact original tools file. The
`original-red` and `candidate-green` directories retain source snapshots, the
runner's original result, raw TAP and process-closure evidence. Final source-gate
and seal receipts are retained beside those phases.

## Limits

This repair implements the demonstrated ordering contract for ordinary native task
records and preserves the cloud's existing read/format behavior. It does not add a
payload decoder, migrate existing rows or certify arbitrary invalid/future record
shapes. It does not provide snapshot isolation between separate page requests:
concurrent edits to ordering keys, additions or deletions can still change page
membership. Existing cloud search ranking and the separate Today summary/briefing
capability gaps remain outside this scope. There is no production, physical-device,
OAuth-session, full application, latency-SLA or TestFlight acceptance claim.
