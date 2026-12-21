# Cloud Today headline

## Delivered behavior

The cloud get_today headline now follows the original native workspace-wide
actionable count. It counts all nonarchived open and in_progress tasks, including
undated backlog, future work and tasks deferred beyond today.

| Actionable count | Original public headline |
| --- | --- |
| 0 | All clear. |
| 1 | 1 open task. |
| N greater than 1 | N open tasks. |

The existing task collection is read and hydrated once, then reused for both
the headline and the unchanged Today pool. The count does not require a second
collection read, a persistent cache, the overview aggregate or a native helper
process. The Today membership predicate, comparator, logical day, task formatter
and rich-content projection are unchanged. Daily briefing remains null.

## Original authority

The original Hanlin handler forwards core.loadToday().summary directly:

- apps/apple/Sources/LorvexHanlinAgent/LorvexHanlinHost.swift, get_today.
- apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+TaskReads.swift,
  loadTodaySnapshot.
- apps/apple/core/Sources/LorvexStore/TaskRepoRead.swift,
  countActionableTasks.
- apps/apple/core/Sources/LorvexDomain/NamingStatus.swift,
  actionableStatusSqlList.

The original count query selects every task with status open or in_progress
and archived_at IS NULL. It has no planned-date, due-date, availability, list,
priority or pagination filter. Native Today uses that workspace count for the
headline while using getTodayPoolTasks separately for the visible task list.

This closes the headline item identified in TODAY_POOL.md. The separate stored
daily briefing item is still open in this delivery.

## Scope

Only the get_today branch in cloud/tools.mjs changes product behavior: capture
the existing task array, count the two actionable statuses, and emit the original
zero, singular or plural headline. Every byte outside that branch is preserved.

Two existing test files explicitly required the former scheduled-today wording.
Their headline oracles are updated without changing their task, date, order,
hydration, rich-content, account, no-write or collection-read assertions:

- today-pool.test.mjs derives independent original COUNT SQL input from its
  existing before-read entity snapshot. It adds no product store query.
- One task-read-hydration.test.mjs function uses its existing original
  single-task hydration rows to calculate the actionable headline.

The parent catalog implementation and its other five changed files remain
byte-identical. No other tool or engine is replaced.

## Executed verification

The nine new local HTTP tests use the actual cloud MCP endpoint, original
CloudStore and synthetic accounts. Their headline reference executes the original
count SQL in an independent in-memory SQLite database. This is SQL-contract and
HTTP evidence, not a newly compiled Swift or physical-device acceptance run.

On the original product, eight headline assertions failed and one unchanged
Today-membership/shape control passed. There was no fixture correction, skip or
cancellation. Examples included an undated open task reported as zero scheduled
today, seven actionable tasks reported as three scheduled today, and 503
actionable tasks reported as two scheduled today. These are scenarios exposing
one headline-contract defect, not eight independent product defects.

After the product change, the same nine new test bodies passed together with
the six affected original Today cases and the one affected hydration case:
16 selected functions passed, with zero failures, skips or cancellations.

Coverage includes:

- Exact zero, singular and plural wording.
- Undated backlog, future dates, deferred availability and started work.
- Completed, cancelled, someday, archived and deleted records.
- Identical IDs in separate accounts.
- Refreshed status, archive and deletion state after original store writes.
- All 503 actionable rows counted while only two belong to Today.
- One task collection read and at most the original four relationship batches.
- Rich task and reminder bytes, component state, tags and dependency membership.
- The existing timezone preference and day-pool transition.
- No mutation of any of the ten cloud tables, SQLite changes or in-memory HLC
  during each new Today read.

Both test processes were reaped, their isolated sessions were empty, and no
cleanup signal or timeout was required. Source manifests before and after each
run matched.

## Bound evidence

Base: 1421901cef1b42d8992bb6722b0034f38b77f6f3.

Evidence directory:
 /mnt/development/projects/evidence/lorvex-today-headline-ffe07f-20261204

| Artifact | SHA-256 |
| --- | --- |
| Original result | 09ddbbf0102e8e57c867e902d5a40afd5864aec01665eeb7dfa2e8bc39558925 |
| Original raw TAP | 8692d5cb9aa6a2f2ec717fdfd3e65cf617daad3cb1bdc669d593da5f92ca4120 |
| Candidate result | 9bf9a3bd6f73db7f92b18eb1cb85cb2895468bb32b1905631c098b2ef899f485 |
| Candidate raw TAP | 29939d122e39d7a6293b28203d7989a86d2c0e1bee77af7e14a446a3514d0f19 |
| Product and oracle edit proof | e1adc2caaaee4a9bc332fea5e6f0da796b858c3babb8c6ab367cef50f00da322 |
| New fixture | df1882cd7d06bdd6e790a30a7d02ee2a49920d8bb0b803473f2c70e16c5fd156 |

The final verification and sealed receipt bind the exact source, original
authorities, test selection, logs, source gates and process closure.

## Limits

This change describes the current account-scoped cloud read. The preexisting
archive truthiness and raw/future payload projection are unchanged. Agreement
with native archived_at IS NULL is scoped to ordinary native-valid archive
values and lifecycle statuses; this is not arbitrary-payload validation or
native future-schema materialization.

The 503-row case verifies completeness and bounded collection reads, not a
latency claim. No production server, account data, schema, authorization,
native helper, app UI, stored daily briefing or TestFlight release is changed
or accepted by this result.
