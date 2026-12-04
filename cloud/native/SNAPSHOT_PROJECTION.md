# Canonical cloud snapshot projection

The cloud gateway uses the original Swift Apply, Workflow, and Outbox engine
for every canonical lifecycle operation. Projection reduces transport and
hydration only for task roots proven independent of the retained graph. It
does not implement an alternate workflow, recurrence, validation, sync, or
rich-content engine.

## Eligibility and complete references

Projection is considered only for start, pause, complete, cancel, and reopen.
Reads, searches, exports, dependency mutations, and deletion retain their
existing paths. The inventory is explicitly pinned to payload schema 005;
a newer server schema disables projection until the reference proof is updated.

Every recognized non-task envelope is retained, including lists, preferences,
tags and task-tag edges, task dependencies, delegations, reminders, checklists,
habits and their children, calendar events/cutovers/links, daily reviews,
briefings, and memories. The action target and all task references are retained:

| Original authority | Retained task references |
| --- | --- |
| ApplyFk.requiredDependencies | Task-tag, calendar-link, delegation, reminder and checklist owner |
| ApplyFk.requiredDependencies | Both endpoints of every dependency, including unrelated and incoming edges |
| ApplyDayScoped / DailyReviewOpsRepo | Every daily-review linked_task_ids entry |
| TaskRolloverReconciliation | Every recurrence/lineage task, spawned_from and recurrence_successor_id endpoint |
| TaskRecurrenceSuccessorID / LifecycleSpawnSuccessor | Every UUIDv8 task, including an otherwise plain detached successor |

The UUIDv8 rule preserves an implicit native reference: completing a recurring
task can address a deterministic successor identity even after that existing
row has been re-rooted and no longer carries lineage metadata. Node does not
calculate successor identities or make recurrence decisions.

Only current-schema plain inbox tasks passing the conservative omission
allowlist can be removed. The allowlist reads the existing immutable payload
contract. Rich documents, custom-list tasks, large/unusual text, unknown keys,
invalid fields, ambiguous lifecycle values and recurrence metadata remain for
the original native validator.

Unknown kinds, redirects, future schemas, any task tombstone, unresolved task
references, or ownerless task-child/edge tombstones select the full snapshot.
Missing daily-review soft references also conservatively select full hydration;
the original engine's accepted soft-reference behavior remains unchanged.

## Clock, transaction and protocol guarantees

Every original envelope version is sent in its original order, including
repeated values. The helper observes that complete sequence and preserves its
maximum for a detached future-clock retry. Sending only the maximum would
change HLC counter advancement.

Projected clocks pass the original public
FutureRecordHold.clockDeferralReason(for:) rule. Canonical formatting alone
does not establish that a version has operational successor headroom. An
unusable omitted clock produces the same incomplete-snapshot rejection as
the original Apply hydration path.

The adapter sends independent_tasks_v2 and requires the same scope in the
response before any cloud entity, audit or receipt is committed. The corrected
helper also supports v1 requests with the clock-hold safeguard. The earlier
draft helper rejects v2, so it cannot silently accept the corrected adapter.
Account selection, optimistic cursor retry, atomic commit, idempotency
fingerprint, output validation and stale-winner rollback are unchanged.

## Counterexamples preserved and corrected

Two actual native failures were preserved before correction:

- An omitted unrelated task at the operational HLC boundary made the full
  helper reject while projection succeeded. Reusing the original native
  FutureRecordHold rule fixes both the reserved physical-day and terminal
  counter cases.
- A plain detached task occupying the reserved successor UUID made full
  completion reject an advanced successor while the broader selector
  initially omitted that row. Retaining the UUIDv8 namespace preserves both
  advanced-successor rejection and native adoption of an eligible plain row.

The initial future-clock retry test also exposed use of only the selected
task's maximum. The complete account maximum is now used for detached retry.

## Focused verification

The corrected native helper passed 16 tests. Gateway verification passed
26 tests with no skips and the actual helper. Checks cover mixed graphs,
incoming/outgoing dependency cancellation, tag-name convergence repairs,
recurrence children, malformed records, missing hard/soft references,
operationally unusable clocks, detached successor identities, full-account
future-clock retry, concurrent writes, cross-account isolation, receipt replay,
stale-output rollback and process timeout/output limits.

Full-versus-projected comparisons require identical canonical envelope payload
strings, envelope metadata, HLCs, task results and changed state. There is one
explicit native nondeterminism: recurring completion mints fresh UUIDv7 IDs for
new checklist/reminder children. That case validates each fresh, unique ID and
its owner, then compares every remaining field using a one-to-one mapping of
only those two IDs. The successor task ID remains exactly equal.

## Synthetic large mixed accounts

The four scenarios below used the original 15,000 ms helper deadline, unchanged.
Frozen-tag cases retain the original 5k/10k fixture inputs plus one tag. Mixed
cases add the tested habit/calendar/tag/dependency/review/recurrence/child/custom
list graph and preserve the total task count.

| Tasks | Account shape | Actions | Helper input | Helper time | Gateway operation |
| --- | --- | --- | --- | --- | --- |
| 5,000 | Frozen tasks + tag | start / pause / complete | 192 KB | 255–425 ms | 520–735 ms |
| 10,000 | Frozen tasks + tag | start / pause / complete | 382 KB | 326–345 ms | 751–838 ms |
| 5,000 | Representative mixed graph | start / pause / complete | 215 KB | 296–326 ms | 535–582 ms |
| 10,000 | Representative mixed graph | start / pause / complete | 405 KB | 346–386 ms | 776–808 ms |

All 12 actions passed. Each checked unchanged independent entity bytes,
unchanged foreign-account rows, receipt replay without another helper call,
and refusal of a foreign task reference. Four real database close/reopens
preserved complete logical table hashes; integrity and foreign-key checks
passed. Fixture setup is not counted as test credit.

The full requests were approximately 6.98 MB and 13.97 MB. Before the selector
expansion, the cached native engine took 14.779 seconds for 5k + tag and exceeded
15 seconds for 10k + tag. The gateway still scans the account to prove
eligibility and transfers its complete clock sequence.

These are synthetic Linux x86_64 results, not production latency measurements.
They do not establish general large-account completion. Task tombstones,
unknown/ambiguous graphs, many retained child owners, rich tasks and custom-list
tasks can still require full hydration. The measured bounds are:

| Tasks | Additional account shape | Selected envelopes | Helper result |
| --- | --- | --- | --- |
| 5,000 | One task tombstone | 5,001, full snapshot | PASS 12.345 s |
| 10,000 | One task tombstone | 10,001, full snapshot | TIMEOUT at original 15 s deadline |
| 5,000 | Checklist on 10% of tasks | 1,002 | PASS 1.954 s |
| 10,000 | Checklist on 10% of tasks | 2,002 | PASS 3.764 s |
| 5,000 | Checklist on every task | 10,001, full snapshot | TIMEOUT at original 15 s deadline |
| 10,000 | Checklist on every task | 20,001, full snapshot | TIMEOUT at original 15 s deadline |

All six bounds and the three timeout failures are preserved. General large-account
performance remains open. No timeout was increased.

## Build and rollout

Build with cloud/native/build.py and run the boundary tests using
LORVEX_CANONICAL_CORE_EXECUTABLE. A helper bundle is architecture-specific; the
Linux x86_64 test bundle is not an Oracle ARM deployment artifact.

Deploy the corrected helper and verified resource bundles before enabling
the v2 adapter. Do not deploy the earlier draft projection helper. Legacy
full-snapshot requests remain supported, and rolling the adapter back to full
snapshots remains compatible with the corrected helper.

The Apple repository-wide static gate previously attempted on Linux did not
pass because macOS packaging probes require ditto, xattr and Apple plist tools;
one Swift probe also lacked the toolchain PATH. That is separate from these
passing cloud/native checks. Existing Apple release owners retain their
native acceptance and TestFlight gates. No production service or data was
modified by this work.
