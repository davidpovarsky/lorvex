# Cloud list detail: original working set and ordering

Date: 2026-12-04. Source base: `903dcc68a9daefc80cad7e5e92f9eb75b01941d1`.
Branch: `fix/lorvex-list-detail-working-set-20261204`.

## Problem and bounded repair

The original Hanlin `get_list_detail` route calls
`SwiftLorvexCoreService.loadListDetail`. That method requests the list's
actionable, non-archived working set through `TaskRepo.ListTasksQuery`, whose
default is `priorityDue/asc`. Cloud list detail previously returned every
non-archived status in storage modification order. Completed, cancelled and
Someday rows therefore entered the working set and its page count, and pages
did not follow the native priority/due/ID ordering.

This change filters list detail to `open` and `in_progress`, then applies the
already accepted list-task comparator before the existing pagination function.
The comparator's body is moved byte-for-byte into one private helper and reused
by `list_tasks`; it is not rewritten or independently maintained twice.
Unprioritized rows are last using the original
`NULLIF(priority_effective, 4) ASC NULLS LAST`, followed by
`due_date ASC NULLS LAST, id ASC`.

Only this membership/order behavior changes. Existing list lookup and error
precedence, account boundaries, archived-list direct lookup, virtual or stored
Inbox metadata, output keys, limits, continuation offsets and task hydration
remain in their original paths. Deferred open tasks remain in list detail;
Today availability is not a list filter. The public priority display fallback
is unchanged and is not used as the raw sorting value.

The product diff reverses exactly to the base after restoring three spans:
the comparator's original inline location, its new private declaration, and
the list-detail task expression. All other product bytes, including Today,
search, summaries, habits, writes, schemas and authorization, are unchanged.

## Original authority

These existing source paths define the bounded behavior:

- `apps/apple/Sources/LorvexHanlinAgent/LorvexHanlinHost.swift`:
  existing tool dispatch to `loadListDetail`.
- `apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+ListReads.swift`:
  account-bound list read, `.actionable` query and default ordering.
- `apps/apple/core/Sources/LorvexDomain/NamingStatus.swift`:
  actionable is exactly open or in-progress.
- `apps/apple/core/Sources/LorvexStore/TaskRepoReadList.swift`:
  non-archived/list filters, default sort and null-last priority/due/ID SQL.
- `apps/apple/core/Sources/LorvexStore/ListRepo.swift`:
  direct list lookup does not exclude an archived list.
- `schema/schema.sql`: original generated `priority_effective` column.

The expected-row correction for the pre-existing Today hydration assertion is
separately grounded in `TaskRepoRead.swift`, `TaskReadBuckets.swift` and
`TaskRow.swift`. It executes their overdue, date-pool, visibility and started
task predicates, with their distinct Today order. Today product code is not
modified by this delivery.

All nine original authority files are hashed in
`new-test-source-proof.json`.

## Why two existing test expectations changed

Before any product or test edits, the two unchanged affected read files were
run once on exact base 903dcc68. The result was **8 passed and 3 failed out of
11**, with no skipped or cancelled cases:

1. Rich list-detail continuation expected the recently fixed `list_tasks`
   order while list detail still used storage order.
2. The bulk hydration case stopped at its first `list_tasks` comparison
   against storage-order expected rows.
3. The account-isolation case stopped at the same outdated ordering
   assumption.

The bulk test's later Today assertion was not reached. It is not described as
an observed fourth failure. Its source expectation still used the former
date-equality membership, so its expected rows are now obtained from the
original native SQL contract as well.

Only the expected-row selection/order expressions and one reference import in
each existing file change. Seed fixtures, the preserved single-task hydration
oracle, public formatting, all deep-equality/rich-byte/account/snapshot/query
assertions and search expectations remain. Rich continuation no longer derives
its expected IDs from another product tool; it uses independently executed
original SQL. No assertion is removed or relaxed.

The new `read-contract-sql-fixture.mjs` is test-only. It creates a small
in-memory SQLite table, selects existing row identities with the original SQL,
then returns the original supplied objects without mutation, normalization or
hydration. It imports no product comparator. These tests do not claim compiled
Swift row decoding or native UI execution.

The earlier five-case `list-task-order.test.mjs` gate is left byte-identical
and is not rerun. Its accepted 903dcc68 receipt remains an immutable
prerequisite; the new delivery retains the actual failures of the two older
files instead of claiming they passed at 903dcc68.

## Actual focused execution

All execution below uses the original local HTTP server, original CloudStore,
synthetic accounts and disposable SQLite. The native-helper environment is
unset, and no helper or Apple build is launched.

| Phase | Actual result | Interpretation |
| --- | --- | --- |
| Unchanged two-file baseline on 903dcc68 | 8 pass / 3 fail, 11 total | Existing ordering-oracle and list-detail compatibility failures retained |
| New six-case fixture on unchanged product | 1 pass / 5 fail | Membership, first-page ordering, selected rich row, archived-list working set and total-count failures; Inbox control passes |
| Final candidate, all three affected test files | 17 pass / 0 fail | Six new cases plus all eleven preserved/corrected affected cases, zero skips/cancellations |

There was no fixture correction between the new six-case RED and GREEN.
Five failing cases represent consequences of the two membership/order gaps,
not five independent product defects.

The final gate finished at **16:11:54 UTC** with source unchanged throughout.
The owned Node process was reaped normally. No cleanup signal, native
execution, production connection or timing claim is involved.

The six new cases cover:

- Open/in-progress membership, terminal/Someday/archive exclusion and retained
  deferred open work.
- Priority/null/due/ID ordering before pagination, stable body-only edits,
  exact continuation and unchanged display fallback.
- Exact authored rich/component bytes, reminders, tags, dependencies,
  metadata and same-ID foreign-account isolation.
- Absent/stored Inbox, default and explicit Inbox creation, account isolation
  and unchanged tombstone refusal.
- Archived-list direct lookup, missing/foreign list refusal, original schema
  bounds and empty offset pages.
- All 201 actionable rows over the existing 200-row page limit, excluding an
  additional Someday row from both pages and totalMatching.

Every new list-detail read snapshots all ten existing tables, SQLite sequence
and total_changes, and the in-memory HLC state. The snapshots remain identical.
Relationship collections are still read at most once per invocation.

## Evidence and exact source

Evidence directory:
`/mnt/development/projects/evidence/lorvex-list-detail-working-set-ffe07f-20261204`.

- `allocation.json`: 66037879e971fcabeaef17bfca4a9bf4bbda0eb9b6172707e94ef9a947b216ca.
- `product-oracle-edit-proof.json`:
  e2fead9fc5e13918f16c0888d0e73890564487a3add0c9d50b859b96d23a3cb2.
- Original existing baseline result:
  a882f8fa074ca3c4b3679104b9fee62e4ac990bf19258b490a770eb5210cca9e;
  raw TAP 2d86dd8299d73431c8be8f02368c8796a0a78fdb8f16f392e28667a4bb537615.
- New original RED result:
  db0b4dd9f807951c19c80192f548322455acec53526d8dd643ce1afbd5bb5d2d;
  raw TAP 1b7a8ca2d9807b49bd168c361208f20cc4db41359c108664fc5fc040cbc0c0b4.
- Final GREEN result:
  c829ddd796d27575077f6e5ab8b0f82f2111aff477350671592186660b45f334;
  raw TAP 3fc3e3a37e770409011f6e86224e010826df3a494df9c8b32d324a54e0c2b161.

Final product SHA256:
`8b40e74aee6ba4df06bd229b45ef64cc1215969cc0360ae984b3772ecaad32f3`.
New six-case fixture:
`088e8d17e85c30b8898056c6219c229a12036593cb2cf380c5096ecfaf064b15`.
Independent SQL reference:
`a58bae682a4b79018daccd35a9a3e9633c7f05df7d174207265071c275aa2889`.
Moved comparator body:
`393f03d911cc5639e4ddcea5fe88391ffc17b9548809d746d11a995a72ec06e0`.

The final source-gate, independent peer, verification and sealed-commit receipts
are separate artifacts; their existence and status must be read rather than
inferred from this document.

## Boundaries still open

This is local HTTP/SQLite read-contract evidence. It does not establish a
physical-device, TestFlight, production, large-account latency or arbitrary
future-payload validation result. The supported ordinary data fixtures do not
prove all historical/malformed sync rows are valid. Separate page requests
still have the original concurrent-edit/snapshot-isolation limits.

Native-only list counters/blocked-task metadata, workspace-wide summary
wording and DailyBriefingRepo parity are outside this repair. The existing
cloud wire shape is preserved. No server deployment or source publication is
performed by this worker.
