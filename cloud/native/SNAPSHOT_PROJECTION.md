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

Every recognized non-task envelope is retained, except the narrowly validated
independent checklist components described below. This includes lists,
preferences, tags and task-tag edges, dependencies, delegations, reminders,
habits and their children, calendar events/cutovers/links, daily reviews,
briefings, and memories. The target and the following task references remain:

| Original authority | Retained task references |
| --- | --- |
| ApplyFk.requiredDependencies | Task-tag, calendar-link, delegation and reminder owner; checklist owner unless its entire validated independent component is omitted |
| ApplyFk.requiredDependencies | Both endpoints of every dependency, including unrelated and incoming edges |
| ApplyDayScoped / DailyReviewOpsRepo | Every daily-review linked_task_ids entry |
| TaskRolloverReconciliation | Every recurrence/lineage task, spawned_from and recurrence_successor_id endpoint |
| TaskRecurrenceSuccessorID / LifecycleSpawnSuccessor | Every UUIDv8 task, including an otherwise plain detached successor |

The UUIDv8 rule preserves an implicit native reference: completing a recurring
task can address a deterministic successor identity even after that existing
row has been re-rooted and no longer carries lineage metadata. Node does not
calculate successor identities or make recurrence decisions.

Only current-schema live plain tasks passing the conservative omission
allowlist can be removed. Their parent is either the canonical inbox or a
unique current-schema live custom-list identity retained in this same account
snapshot. Every list row is retained; missing, deleted, historical or ambiguous
custom-list parents keep their task components in native hydration. See
CUSTOM_LIST_PROJECTION.md for the original parent/fallback proof and checks.
The allowlist reads the existing immutable payload contract. Rich documents,
large/unusual text, unknown keys, invalid fields, ambiguous lifecycle values and
recurrence metadata remain for the original native validator.

Unknown kinds, redirects, future schemas, unresolved task references, or
ownerless task-child/edge tombstones select the full snapshot. Missing
daily-review soft references also select full hydration; the original engine's
accepted soft-reference behavior remains unchanged.

Task tombstones are retained rather than forcing a full snapshot. The original
ApplyTaskDelete resolves their recurrence neighbors and child/edge effects.
Every such task reference is retained by the same inventory above; no plain
omitted task can match a recurrence descendant/predecessor query. A delete
carrying a full, otherwise plain task payload is still retained.

## Independent checklist components

A checklist is omitted only together with its live, plain owner task, and only
when no other typed or soft reference requires that owner. Retaining an owner
also retains every one of its checklists. The checklist allowlist requires the
exact eight schema-005 keys, coherent envelope/payload identity and version,
canonical lowercase UUIDs, safe nonnegative integer position, and exact
millisecond UTC timestamps. UUIDs use the original generic canonical format;
real cloud UUIDv4 and native UUIDv7 identities are both covered. The separate
task UUIDv8 protection remains.

Admitted text is a conservative subset unchanged by the original Unicode
scrubber: small visible NFC text, no trimming change, and only Unicode letter,
mark, number, punctuation, symbol and space-separator categories. This includes
Hebrew and niqqud, Arabic, CJK and English. Controls, bidi/joiner characters,
unpaired surrogates, unusual text and larger values are retained with their
owners for original validation; they are not normalized by the selector.

Native recurring completion/cancellation can insert freshly minted checklist
IDs. All existing checklist identities remain for these actions unless the
target is explicitly non-recurring, with no lineage or authorization metadata.
This preserves possible uniqueness barriers without assuming random IDs cannot
collide. Start, pause and reopen do not mint checklist IDs.

The selector does not omit child deletes, missing-owner rows, invalid payloads
or future schemas. Every original envelope clock, including omitted checklist
clocks, still passes the original helper's operational eligibility check.

## Clock, transaction and protocol guarantees

Every original envelope version is sent in its original order, including
repeated values. The helper observes that complete sequence and preserves its
maximum for a detached future-clock retry. Sending only the maximum would
change HLC counter advancement.

Projected clocks pass the original public
FutureRecordHold.clockDeferralReason(for:) rule. Canonical formatting alone
does not establish that a version has operational successor headroom. An
unusable omitted clock produces an incomplete-snapshot rejection. When a
retained row also fails Apply validation, the internal error-class precedence
can differ from full hydration; the recorded case preserves the same public
422 response and leaves every cloud table unchanged. Universal internal stderr
parity is not claimed; see CUSTOM_LIST_PROJECTION.md.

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

The corrected v2 helper initially passed 16 native tests. The subsequent
validation memo and SQL statement reuse checkpoint passed 27 native tests.
The component selector uses that unchanged, immutable helper; it does not
rebuild or replace the original engine. Current gateway verification passed
44 tests with no skips, including 40 component and 33 wire-specific
full-versus-projected native comparisons. See PROJECTION_WIRE_GUARD.md for the
preserved wire counterexamples and conservative correction. Checks cover mixed graphs,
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

## Frozen tombstone and dense checklist accounts

The component selector was also tested against the exact frozen inputs that
still exceeded the deadline after native SQL reuse. The 10k dense input has
20,001 envelopes; its envelope-array SHA-256 is
c80f3bf6f06c5e9fc59b96226b8588c312592f450372d84d5fb69be60ad16e47,
identical to the original failing input. Fixture IDs were not changed.

Before this selector change, the same native helper required 9.393 seconds for
5k tasks plus a tombstone and 12.888 seconds for 5k tasks with a checklist on
every task. Both 10k cases still timed out at the original 15-second deadline.
All earlier failure receipts remain preserved.

| Tasks | Account shape | Actions | Retained envelopes / all clocks | Helper time | Gateway operation |
| --- | --- | --- | --- | --- | --- |
| 5,000 | One task tombstone | start / pause / complete | 3 / 5,001 | 246–270 ms | 494–535 ms |
| 10,000 | One task tombstone | start / pause / complete | 3 / 10,001 | 311–361 ms | 756–850 ms |
| 5,000 | Checklist on every task | start / pause / complete | 3 / 10,001 | 301–335 ms | 589–825 ms |
| 10,000 | Checklist on every task | start / pause / complete | 3 / 20,001 | 463–717 ms | 1,087–1,552 ms |

These 12 measurements bind the component checkpoint before the subsequent
wire-eligibility correction. The corrected selector produces exactly the same
selection for these frozen inputs; new combined-source timing is recorded
separately. All 12 actions used the unchanged 15,000 ms helper deadline. Maximum input was
762,710 bytes, including all 20,001 original clocks. Protected entity bytes and
foreign accounts remained unchanged after every action; replay did not spawn a
helper. All four persisted databases reopened with equal complete logical
table hashes, integrity checks and foreign-key checks passing.

These are synthetic Linux x86_64 measurements, not production latency or a
general large-account completion claim. Rich tasks, custom-list tasks without
a proven live parent, unusual or ambiguous graphs, and dense checklists during recurring completion/cancel
can retain many rows or select full hydration. The gateway still scans the
account to prove eligibility and transfers its complete ordered clock sequence.
The unsupported full-hydration bounds remain open; no deadline was raised.

Evidence for the component checkpoint is preserved under
/mnt/development/projects/evidence/lorvex-cloud-performance-ffe07f-20261204:

- component-correctness-dispatch.json, component-correctness-result.json
  and component-correctness.log: 37 passing tests, exact source bindings.
- component-large-exit.json and component-large-regression.json: all
  12 actual gateway actions, timing, isolation, replay and durable reopen.
- component-frozen-dense-equivalence.json: exact equality with the original
  20,001-envelope failing fixture.
- component-projection-verification.json: final source and evidence hashes,
  reference proof, accepted scope and remaining limits.

The immutable helper SHA-256 is
74ec0a77e3f82ce21be4317c4b2153b76816d5de44a5a672651434c85dbd33c7.
These receipts bind the SQL-cache checkpoint and component candidate. A later
combined-source helper must have its own build and affected-check receipt;
these measurements must not be relabeled as results from a different binary.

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
