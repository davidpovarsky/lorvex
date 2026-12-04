# Habit command snapshot projection

## Status and source boundary

This is an isolated source candidate based on Node bridge
`55cd5ef078accf5415042692ef394010c4286f13`. It is not an activation or deployment.
The shared original Swift habit command, its strict capability response and its
Apple reference gate are separate required dependencies. The previous task-only
helper is not a successful habit implementation.

The change is limited to `cloud/canonical.mjs`, the focused test
`cloud/habit-snapshot-projection.test.mjs` and this document. There is one existing
selector and one existing snapshot/checkpoint/receive transaction. No second
mutation engine, parser, database, MCP server or plugin is introduced.

At the source checkpoint on 2026-12-04:

- Product SHA256: `728c1721e4d6bf624e14cc821e60796b75d141a02fc25bdfcf92c7d2d942314e`.
- Test SHA256: `083c926ada93c2a16ea977c5d949259b779855e6a7ad0d5fc08cbee754e7523c`.
- Four selected omission/closure/original-selector checks passed with zero skips.
  The actual native comparison functions have **not run**.
- No 5,000/10,000-task habit latency, native success, Apple acceptance or
  production availability result is claimed.

## Why a habit command can use the original selector

The original shared habit command reads the target habit, its dated completion
and skips, retained habit history and the original milestone/cadence context.
These records all remain in the snapshot. Its direct task read seed is empty.
An identical textual identifier in the task and habit entity kinds does not form
a relationship; the task is still subject to the normal graph rules.

The existing task wrapper still starts with the requested task identifier and
accepts exactly its original five lifecycle actions. The habit wrapper accepts
only `complete_habit` and `uncomplete_habit`. Both wrappers enter the same
conservative selector. The gateway's only transport change selects the correct
wrapper before invoking the existing command transaction.

The selector keeps the original Apply closure, including:

- Both endpoints of dependencies, task tags, delegation, reminders and calendar
  links; all soft daily-review task references.
- All recurrence metadata and lineage endpoints, reserved UUIDv8 task identities,
  task death barriers and unresolved references.
- Every recognized non-task record, except a valid checklist component whose
  plain task owner is independently eligible for omission.
- All habit definitions, current and historical completions, skips and policies.
  No history, metrics, milestone or reminder rule is reimplemented in Node.
- Every list, with custom-list task omission allowed only for a unique current,
  live and identity/version-coherent parent.

The exact original guards are reused. The five source replacements can be
reversed to recover every byte of the sealed bridge's `canonical.mjs`.
The full task response, fingerprint, receipt, audit, clock, receive and retry
code remains unchanged by this candidate.

## Wire and clock constraints

Only canonical, scalar-safe, small, plain current-schema task/checklist records
can be omitted. The original raw JSON round-trip, Unicode scalar and UTF-8 device
bounds, field allowlists, type/value/date checks, row/payload identity, version
coherence and recurrence restrictions remain in force.

Noncanonical encodings, malformed or unknown rows, future schemas and unresolved
references remain with the original native validation or force the full path.
This does not claim support for arbitrary future schemas. No JavaScript
normalizer or alternate JSON parser is added.

A projected habit request uses the distinct internal scope
`independent_tasks_for_habits_v1`, together with the existing new habit command
contract `habit_completion_v1`. The original task scope remains
`independent_tasks_v2`. The native habit entry must explicitly admit the new
scope, while the original task entry must refuse it.

The ordered sequence of **all** account envelope versions is retained, including
duplicates and clocks from omitted tasks/checklists. Retained entity order is
unchanged. Safe high-water and unusable-clock outcomes must be compared against
the actual original full hydration path before acceptance.

The original Node bridge requires an exact command and scope acknowledgement
before committing. A projected request cannot be committed using an old helper
that silently ignores the scope. A full habit request also rejects an unsolicited
scope acknowledgement.

## Transactions and public behavior

The existing account snapshot transaction still checks the target and original
date validator, captures the account change cursor and reads the account rows.
The original helper executes outside the SQLite writer transaction. The commit
transaction checks for a receipt first, verifies the captured cursor, applies
the original wire envelopes, writes the audit and caches the full original
public MCP response.

Request-ID replay remains ahead of current target/helper availability checks,
including legacy receipts and replay after later target deletion. The complete
raw habit catalog remains the public response. The private command/scope fields
do not enter the public request fingerprint.

The 50,000-entity account limit is enforced before selection. The 32 MiB process
input/output limits, original 15,000 ms process timeout and three checkpoint
attempts remain unchanged. No increase in a timeout or retry count is part of
this change.

## Focused verification

The four executed selection tests cover:

1. Equal task/habit textual IDs without aliasing, exact retained history and
   full behavior when there are no eligible tasks.
2. Hard/soft references, recurrence, reserved identities, tombstones and
   malformed checklist ownership.
3. Future/unknown/unresolved/full fallbacks and raw-wire ambiguity retention.
4. The unchanged original task selector imported from the sealed bridge:
   nine actions on five distinct account graphs, including unsupported actions.

These tests prove selection and source preservation only. They do not execute
the Swift command or prove its semantic independence.

Five additional native functions contain 29 planned full/projected comparisons:

- Partial, absent, equal-target, above-target, uncomplete and archived behavior.
- Mixed native graphs, histories, recurrence, list repair and death barriers.
- Omitted high-water clocks and original rejected clock boundaries.
- Raw JSON/device/scalar ambiguity and historical/future records.
- The original task lifecycle family after selector factoring.

The native harness pins the actual helper SHA256, forwards actual JSON to that
executable, retains input/stdout/stderr and process receipts, and compares the
entire native response apart from the explicitly acknowledged scope. Payload
strings are compared byte-for-byte. When a conservative fallback produces the
exact same request, the actual full-path result is reused with a byte equality
assertion; it is not counted as a second execution.

The known dual-cause internal diagnostic ordering case is explicit. A malformed
list and an unusable omitted clock may fail at different internal boundaries;
the test requires the same rejection and preserves both diagnostics, rather than
claiming universal internal error-class equality.

The separate HTTP owner tests actual successful writes, receipt replay,
concurrent requests, durable reopen and protected account/rich data against the
full habit bridge. Those tests use the real helper. No synthetic response is
accepted as native success in this lane.

## Reproduction

Use an immutable new native helper built from the shared original command and
its source manifest. Do not point the native gate at the old task-only helper.

```sh
LORVEX_HABIT_PROJECTION_BASELINE_CLOUD=/absolute/path/to/sealed-55cd/cloud \
  node --test --test-reporter=tap --test-name-pattern='^selection:' \
  cloud/habit-snapshot-projection.test.mjs
```

For the complete gate set `LORVEX_HABIT_PROJECTION_EXECUTABLE`,
`LORVEX_HABIT_PROJECTION_SHA256`, an existing empty
`LORVEX_HABIT_PROJECTION_EVIDENCE` directory and the same baseline directory.
Run the same file without the name filter and require zero skipped native
functions. Keep the original library runtime configuration if the immutable
helper needs it.

## Performance and remaining limits

The intended performance comparison uses the same frozen synthetic account and
the same new helper through the full bridge and the projected bridge. Record
account/entity counts, exact request bytes, full ordered clock counts, actual
native process-boundary time, total canonical gateway-command time, outcome,
durable state and evidence hashes. These measurements exclude HTTP and OAuth;
those public paths have separate actual integration tests.
Run the 5,000 and 10,000-task comparisons only in a measured, uncontended window.
A 15-second full-path timeout is a censored failure, not a latency value from
which to claim a speedup ratio.

This change still reads and inspects the full account in Node and sends every
ordered clock. It does not make input size or CPU cost constant. Dense graphs,
rich/recurring tasks, unresolved/future records and large habit history may
retain most or all of the account. Their remaining limits stay open.

Previous task performance and ARM build receipts belong to their own exact
sources. They are not habit performance evidence for this candidate. The
original Apple/UI owner, TestFlight gates and production services remain
separate; no production load, restart or user-data change is authorized by a
source-only test result.

## Evidence

The private evidence root is
`/mnt/development/projects/evidence/lorvex-habit-snapshot-projection-ffe07f-20261204`.

- `allocation.json`: SHA256
  `8579812c4cbb9e4857119df1028ec2f37f6da9b2ff310c55ca9565a973c19fdf`.
- `product-edit-proof.json`: SHA256
  `3037a83a5aa68109d57beadcd802d0745cf7ad12c1512571713d7220bea6fc42`.
- `selection1-result.json`: SHA256
  `ebf0a824da7e0fa0b1947ba9d93cd9233189ec3d230a6e4fe07b17f1b2510e02`.
- `selection1.tap`: SHA256
  `020b49bf62b995caffb2258a804f0299c2a8b354d98a81c3983686db2b84f5e8`.

Append terminal native/performance results only after actual execution; retain
every original failure and distinguish product, fixture and environment errors.
