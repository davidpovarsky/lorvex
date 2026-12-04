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

The source candidate `18bb30aef8d502ea8dffc04950d78321c7b04040` was
actually exercised on 2026-12-04. Its product and test files remain unchanged:

- Product SHA256: `728c1721e4d6bf624e14cc821e60796b75d141a02fc25bdfcf92c7d2d942314e`.
- Test SHA256: `083c926ada93c2a16ea977c5d949259b779855e6a7ad0d5fc08cbee754e7523c`.
- The complete gate passed all nine functions: four selection checks and five
  native differential functions covering 29 full/projected comparisons through
  56 actual helper processes. No function was skipped or cancelled.
- Four synthetic shared-host observations were recorded for the original
  5,000- and 10,000-task fixtures using the same qualified native executable.
  A later independent review found different setup timestamps in the three
  added habit rows. These observations do not qualify as identical-input
  paired performance results. The corrected fixture's first admission ran
  zero cases because the CPU capacity guard failed. A later admitted phase
  recorded all four fixed-input cases and passed explicit paired-identity
  checks. Its separate observations are recorded below.
- These results do not establish Apple service/UI acceptance, ARM or Oracle
  behavior, deployment, or production availability. The Apple reference gate
  remains a separate required dependency.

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
unchanged. Safe high-water and unusable-clock outcomes were compared against
the actual original full hydration path in the retained native gate.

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

The four selection tests, also included in the final nine-function gate, cover:

1. Equal task/habit textual IDs without aliasing, exact retained history and
   full behavior when there are no eligible tasks.
2. Hard/soft references, recurrence, reserved identities, tombstones and
   malformed checklist ownership.
3. Future/unknown/unresolved/full fallbacks and raw-wire ambiguity retention.
4. The unchanged original task selector imported from the sealed bridge:
   nine actions on five distinct account graphs, including unsupported actions.

These tests prove selection and source preservation only. They do not execute
the Swift command or prove its semantic independence.

Five additional native functions executed 29 full/projected comparisons:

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

### Phase 1: retained observations with a setup-identity limitation

The four actual observations used the same frozen original task/tag fixture
at each size and the same qualified helper through the full and projected
bridges. Each case used a fresh Node process and a fresh synthetic SQLite
database. The fixture added a habit, dated completion and skip for the command.
The logical time, command, original task/tag payloads and ordered HLC versions
were fixed. However, the complete canonical account inputs were not identical.

Independent review found that the original `projectServerPayload` stamps
`updated_at` using the actual wall clock. Those fields differed in the three
added payloads between full and projected cases. The previously written claim
that the entire synthetic account was frozen across each pair was therefore
incorrect. The original source, receipts and inputs are retained unchanged.
The table below records individual observations and their per-case functional
postconditions; it does not establish a controlled paired performance result
or cross-case output equality. This fixture issue does not invalidate the
separate 29 native differential comparisons.

The original plan sought an uncontended window. The actual window was an
explicitly shared development-host sample: the independent original ARM job
continued. The runner required an `idle_percent` admission metric of at least 50%,
4 GiB available memory and 3 GiB free disk before each case. This Linux
metric is explicitly CPU idle plus iowait, not pure idle CPU. Actual admission
showed about 71–73% in that metric and more than 12 GB available memory. Per-second CPU, memory
and pressure observations are retained; pressure was not uniformly zero.
These observations therefore do not qualify as uncontended or production
benchmark acceptance.

The measured boundary starts immediately before the existing canonical gateway
command and ends when it returns or throws. Seeding, evidence encoding, file
writes and postcondition assertions are outside that interval. Native time is
the recorded helper-process boundary within the command. HTTP and OAuth are
outside both intervals.

| Tasks | Path | Gateway command | Native boundary | Input entities | Input bytes | Outcome |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| 5,000 | Full account | 9,385.365 ms | 9,295.579 ms | 5,004 | 6,981,241 | Success |
| 5,000 | Projected | 642.353 ms | 256.312 ms | 4 | 192,576 | Success |
| 10,000 | Full account | Original 15-second timeout | Censored | 10,004 | 13,971,241 | Rejected; persistent state unchanged |
| 10,000 | Projected | 1,908.446 ms | 573.318 ms | 4 | 382,576 | Success |

The projected inputs retain all 5,004 or 10,004 ordered account clocks,
respectively. The smaller entity set avoids hydrating thousands of unrelated
tasks in the original native temporary store; it does not discard their clock
constraints. Both successful projected cases and the successful 5,000-task
full case emitted the original two native envelopes. They reached completion
value 3 from 2, retained the original note and creation time, and removed the
matching skip. All other owner rows and the foreign account remained identical.

The successful-case receipts also verify durable reopening, SQLite integrity
and foreign keys, exact request replay without another helper invocation, and
a foreign account refusal without writes or changes to HLC state/counters. The timed-out
10,000-task full request left all persistent rows unchanged.

The observed 10,000-task full command returned its timeout error after
15,432.817 ms at the gateway boundary, including process termination overhead.
This is a censored failure, not a completed-operation latency or a denominator
for a speedup claim. Every helper retained the original 15,000 ms limit.

Each entry is one observed sample, not a median, percentile or SLA. These runs
do not measure peak RSS, cold operating-system caches, device UI latency,
network transport, Oracle production hardware or dense linked-task graphs.

### Corrected fixture and phase 2 admission

A separate benchmark source now loads the exact three added wire envelopes
from each original full-path input. Their raw payload strings, field order,
metadata and setup timestamps are fixed identically for the full and projected
case at each size. The original benchmark remains unchanged. From the account
row construction onward, the corrected benchmark's measured boundary,
assertions, command and cleanup are byte-identical to the original source.
An independent source review verified this preparation.

The new controller retains the original capacity and timeout guards and adds
explicit paired checks for whole fixture identity, command fields, ordered
clock versions, retained raw envelopes and successful native output equality
apart from the required scope acknowledgement. A timed-out full path remains
censored and cannot supply a successful output comparison.

The first corrected attempt ended at 2026-12-04 15:42:21 UTC with
`PARTIAL_ADMISSION_BLOCKED`: the measured idle-plus-iowait metric was 0%,
below the unchanged 50% admission requirement. Available memory was 11,984,773,120 bytes and free disk was
11,679,748,096 bytes. No benchmark Node process or native helper was launched;
zero corrected cases ran. The supervisor is absent. That blocked attempt is
retained separately from the later admitted phase below. No native 54-test
gate or 29-comparison differential gate was repeated for this fixture-only
correction.


### Phase 3: actual fixed-input observations

Phase 3 started at 2026-12-04 16:08:21 UTC and ended at 16:09:25 UTC. Its
controller differs from the prior controller only in its new evidence path.
All four cases were recorded, and its explicit paired-identity assertions
passed. The original task fixtures, added wire envelopes and complete account
fixture hashes match within each size. Command fields, retained raw envelopes
and the full ordered version sequence match. The successful 5,000-task native
responses are equal after removing only the required scope acknowledgement;
their embedded payload strings remain exact.

| Tasks | Path | Gateway command | Native boundary | Input entities | Input bytes | Outcome |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| 5,000 | Full account | 10,244.070 ms | 10,142.085 ms | 5,004 | 6,981,241 | Success |
| 5,000 | Projected | 948.629 ms | 462.425 ms | 4 | 192,576 | Success |
| 10,000 | Full account | Original 15-second timeout | Censored | 10,004 | 13,971,241 | Rejected; persistent state unchanged |
| 10,000 | Projected | 1,154.852 ms | 334.753 ms | 4 | 382,576 | Success |

The 10,000-task full path returned its timeout error at 15,414.322 ms including
termination overhead. It has no completed native response for comparison and
is not a completed-operation latency. The controller explicitly records that
limitation. Both projected requests retain all 5,004 or 10,004 ordered clocks.
Each successful case produced the original two envelopes and passed the
protected-row, foreign-account, durable-reopen, integrity, foreign-key,
request-replay and foreign-refusal assertions. The full timed-out request
left all persistent rows unchanged and passed reopen/integrity assertions.

The original ARM build/test job was already terminal for this phase. Actual
per-case admission samples ranged from 63.0% to 97.481% for the controller's
`idle_percent` metric, which sums CPU idle and iowait. That range is not pure
idle CPU. The original memory and disk guards also passed. Per-second pressure observations remain
part of the receipt, including nonzero memory and I/O pressure. These are
single synthetic observations on a shared development host. The controlled
input checks do not turn them into an uncontended benchmark, repeated latency
distribution, Oracle result or device acceptance.

All four owned Node process groups were reaped with exit 0, no cleanup signals
and no remaining descendants; the supervisor is absent. The full timeout is
still a rejected product outcome, even though the measurement harness correctly
recorded it. Independent final evidence review remains a separate seal step.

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

Terminal results retained for the unchanged `18bb30ae` product/test source:

- `native-differential1/result.json`: SHA256
  `41ce2985838425bb766e407dfadcbc22dfb32be22e9acb1c5cb2f34547010012`.
  Completed 14:37:12 UTC: nine functions, 29 comparisons, 56 actual processes,
  zero failures/skips/cancellations.
- Raw native gate log SHA256:
  `373f64a164847333285f6e9651286c6bf0cce858327ae22204f9b9c13bf30007`.
- `habit-large-phase1/result.json`: SHA256
  `dbe2393e826821ece982fd3b818cc64a87c80c92df51bcbcc6fc726b900a4ee9`.
  Four cases completed 14:57:32 UTC, with all owned Node/helper processes closed.
- Benchmark source `habit-large-regression.mjs`: SHA256
  `11d180c77aea8b5a87c9fe55431fa6348c9cf8ab7a4f8933a71b6c282b513581`.
- Phase 1 independent setup-identity limitation review SHA256:
  `68f0fa619ef76e804f8c2abfdf523af6701d9ea98c48badef16e2ce6af36e83e`.
- Corrected benchmark `habit-large-regression-fixed-input.mjs`: SHA256
  `c94f7b3f5ce8c61c32a6e2a3ad3c5652f133a2868c481cf7bc1ee73b7ad78bbd`.
- Frozen added-envelope fixtures, 5,000 and 10,000 tasks: SHA256
  `e22eefa114c0336fd35b8aa508f4d8bf8ce4d9e0deb64ef743fa2e31a9095781`
  and `73274278081f015c081de1376edf9c3c352d84667843812aa9f7b94a03986de9`.
- Fixed-input preparation receipt SHA256:
  `e08d68492b50cb5df024e07eb79b83592dd72ec9fc66937a54ffefe2b7ca7120`.
- Independent corrected-fixture source review SHA256:
  `aad2f2b8e6dd098428ef684f7d1e6d155f34dd4bbce5f1dfc2b0f94eabba415a`.
- Corrected controller `run-habit-large-phase2.py`: SHA256
  `9a3019a06cda85d5bce790ee28b53eb6b7dfba5f9565dc842e72926b0aad1168`.
- Zero-case admission result `habit-large-phase2/result.json`: SHA256
  `b7e9553005403cf274ae8104bcadb89e1df3d0e0625d77e31b2424dc975f3cbe`.
- Actual fixed-input phase `habit-large-phase3/result.json`: SHA256
  `25a83b00d9c6d7ecab26dc8eba030b38af930c1d31126e400f8ddbff61299afa`.
  Four cases recorded; paired input identity passed; terminal 16:09:25 UTC.
- Phase 3 controller SHA256:
  `84169a7b5d34c5e16915d3ff06930d87703126bd636f91e3227dbf70e8bee841`.
  Only the phase path differs from the prior controller.
- Phase 3 preparation and dispatch SHA256:
  `9f6d7444b070eb8c1da2148ea7b406259aa24a94ed53a9596c90344f9f5b575e`
  and `6dd2b1d419611da2944145c9f8a291c906a722b719ea0efba4ce929fbe478ec6`.
- Fixed-input case receipts, full5k/projected5k/projected10k/full10k:
  `3faab209dad1bd4ec0ef256215f09de4693aa12cc0bb7d61ed0b7985c0590580`,
  `b51664594f2fac7f23595f959163cba8c0cb9803401c689a0c54b8dba1822caa`,
  `a1000988dc88ce5d2eea61ea80bfde8db9828c9132dcedb07a717b2c600df001`,
  `006186a947de3498146516f3eb9f5b07619b66bd7491c83f3c621a63ceb4569d`.
- Qualified helper SHA256:
  `c230fb9f9bc7a78a3718823cb1ad46d7a417fdbda25a71c5079e6e4cf32efe92`.
- Helper source manifest SHA256:
  `3a8784df6e36f16436d81ee2dc56eb1b28fa12e3cb1ec7104bfd8901f0b89ef2`,
  source revision `2be39bde11a620145f31fc527126fc670b41630c`.
- Original native 54-test build receipt SHA256:
  `970beddfcacb2c164d178e60461e525c52fa48c84cb040f98affa149414b98c1`.
- Qualified copied-helper runtime receipt SHA256:
  `a4388a0c05ba890e485d448c9f40d896c74eef82adbc440aff72de21f121a6a7`.

The native supervisor's pre-execution count check was corrected to count 29
distinct process-receipt identities, since the unchanged task lifecycle family
intentionally reuses a descriptive label for two different reopen operations.
No test assertion, selected case or product byte changed. The original
unexecuted supervisor and exact correction proof are retained; this was not
an actual failing native run.

The original full-path 10,000-task timeout remains a failed/censored outcome.
Later documentation commits do not reattribute these runs to changed product
sources, and no build or test was repeated merely to change the document.
