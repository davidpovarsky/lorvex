# Original Swift habit command: cloud bridge

## Status and release gate

This change prepares the existing cloud gateway to execute complete_habit and
uncomplete_habit through the original Swift habit command. It does not implement
habit state transitions in JavaScript.

The bridge has 20 focused transport/HTTP checks and six unchanged task-bridge
checks passing on the earlier source described below. A later test-only follow-up
also passed all nine actual HTTP-to-native cases against the qualified original
shared Swift helper. These are distinct gates; the earlier protocol fixtures
are not relabeled as native execution.

The previous immutable task-only helper correctly refuses the new habit commands.
The compatible shared Swift helper now has the source-bound acceptance recorded
below. Deployment still requires the coordinated compatible artifact; neither
this document nor the local HTTP gate establishes production release acceptance.

## Why the path changes

The previous cloud writer assigned every completion value 1, reset the note
and creation timestamp, and constructed a skinny deletion payload. The original
app command has count, skip, archive and preservation behavior owned by Swift.
The focused compatibility test invokes the actual previous cloud module and
records a completion changing from two to one with its note lost. That
observation is separate from the new transport's success tests.

The public tool names, argument schemas and response shape stay the same.
The habits property remains the raw account-scoped habit catalog. No progress,
milestone, target-count or renderer model is added to the public result.

## One existing persistence path

The former task-only canonical loop is factored once into a private command
runner. Both families use its existing account snapshot transaction, bounded
native process, checkpoint retry, envelope validation, receive transaction,
audit and receipt insertion. The task entry point and serialized task receipt
remain unchanged. The store, server, schema, fingerprint helper and native
sources are not edited.

A habit call proceeds as follows:

1. Validate the existing public tool schema. Read any keyed receipt before the
   current habit, date, helper availability or snapshot.
2. In the original account transaction, require the account and same-account
   habit, invoke the existing tool's validDay, then capture the full ordered
   account snapshot and its change checkpoint.
3. Invoke the original helper outside the transaction with the additive private
   command contract. No JavaScript write fallback is available.
4. Require the helper's exact contract, executed habit identity and date.
   Reject an unsolicited projection scope before accepting envelopes.
5. In the existing commit transaction, check the receipt again, compare the
   account checkpoint, receive all emitted rows, and capture the public raw
   catalog once. Insert the original composite habit audit identity and the
   keyed response in that same transaction.

The existing three-attempt checkpoint limit, 15-second default process deadline,
32 MiB process input/output bound and 50,000-entity limits remain unchanged.
All emitted rows roll back if receipt insertion or any accepted winner fails.

This first bridge sends a **full snapshot** for habits. The task projection
selector and all of its guards are byte-identical to the parent source.
Large habit accounts and histories have no new performance acceptance here.
A separately reviewed projection is not enabled by the new dispatcher.

## Additive private protocol

The original task request and result remain unchanged. Habit requests additionally
carry the following private contract, alongside the ordinary account envelopes,
device, time and timezone:

    {
      "command_contract": "habit_completion_v1",
      "action": "complete_habit",
      "arguments": {
        "id": "the-public-habit-id",
        "date": "2026-12-04"
      }
    }

The public request ID is not sent to the helper and the private contract is not
included in the public request fingerprint.

The response must acknowledge command_contract "habit_completion_v1" and
return result with habit_id and date, with the existing boolean changed and
envelopes. The identity must name the command actually executed by Swift;
the bridge compares it exactly with the public identity. An echoed unexecuted
raw ID is not sufficient.

The changed flag can include original hydration repairs. It is not required to
equal the number of completion envelopes, and no count or milestone calculation
is performed by this bridge. These values stay in the original Swift command.

A full request does not accept an unsolicited snapshot_scope. No projection
scope is enabled for habit calls in this change.

## Receipt and compatibility behavior

Existing habit receipts use mcp_tool, request_fingerprint and mcp_response.
The bridge reads that exact shape without requiring a new marker, so a legitimate
pre-upgrade retry still returns its first response after the habit is deleted
or the helper becomes unavailable. Missing fingerprints retain the original
reconciliation error, and tool/fingerprint conflicts retain the conflict error.

New habit receipts keep these original fields and add the private contract and
entity identity as metadata. The actual previous cloud reader can replay them.
The complete first MCP response is stored inside the commit transaction;
replay does not recompute a catalog after later changes. The audit identity
remains the habit ID plus the requested day.

The helper-unavailable error is canonical_core_required. A configured
incompatible old executable that exits unsuccessfully retains the existing
process error canonical_transition_rejected. Missing or wrong command
acknowledgement is canonical_command_protocol_mismatch; unsolicited projection
scope is canonical_snapshot_protocol_mismatch.

For authenticated HTTP calls the existing schema, target, civil-date and write
scope boundaries are preserved. The private direct canonical API also reads
the account timezone, so an invalid direct account ID can fail with
account_not_found before the habit lookup. Universal private-API error-order
parity is not claimed.

## Focused evidence

Base: 2bede6eb1f33414a69faba7534f4d67f1d8cd04d.

The first focused gate passed 20/20 with zero skips. Its original task helper
control accepted the same small account before both new habit commands were
refused. Full table and in-memory clock snapshots were identical after each
refusal. The helper's SHA-256 is
348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8.
These are incompatibility and data-preservation checks, not native habit success.

The unchanged canonical.test.mjs gate passed 6/6 once on the same product
bytes. A separate old/new comparison in the focused gate also verifies exact
serialized task receipt bytes, in addition to returned task equality.

Other focused checks cover two actual SQLite connections using one request ID,
account checkpoint retry and exhaustion, whole-output rollback, full deletion
payload retention, no-op receipts, legacy response compatibility, account/rich
state preservation, acknowledgement rejection and original HTTP write scopes.
No native compilation, production operation or timing benchmark was run.

The test runner loads exact previous canonical.mjs and tools.mjs from the
base commit using LORVEX_HABIT_LEGACY_CLOUD; unchanged dependencies are bound
by hash. LORVEX_HABIT_OLD_NATIVE_EXECUTABLE selects the immutable original
helper. Both are required by the recorded final gate; running without them
would skip relevant compatibility checks and would not reproduce this evidence.

The external project evidence directory is
/mnt/development/projects/evidence/lorvex-habit-native-bridge-ffe07f-20261204.
It preserves the allocation/ownership audit, exact baseline modules, executed
source snapshots, runner commands, raw logs, source comparisons and final
receipt. The functional logs are gate1.tap and task-regression.tap.

The source-bound shared Swift helper and the composed HTTP-to-native path now
have the later acceptance recorded below. Affected original app checks,
separately scoped large-account projection and deployment acceptance remain
required. Existing full-snapshot limits, physical-device gates, OAuth owner
actions and production release restrictions remain open.


## Actual HTTP integration gate

A child change extends only the existing HTTP test file and this document.
The original seven HTTP tests remain byte-identical. On 4 December 2026 the nine
new selected cases passed with the immutable newly built original Swift helper.
The run ended at 14:30:00 UTC with nine passes, no failures, skips or cancellations.

The cases cover partial and absent completion, a reduced target, the at-target
no-op, full prior-payload removal and absent removal, archived refusal followed
by reuse of the same request ID, durable response replay after reopen and later
deletion, and distinct/duplicate concurrent HTTP requests. Protected rich task
and foreign-account bytes are asserted, with actual list_habits readback where
relevant. The baseline uses full snapshots and makes no projection or timing
claim.

A transparent test-only observer forwards the real executable, arguments, input
and output unchanged and records actual PIDs, exits and hashes. Only the two
concurrency cases hold the first two stdin buffers until both real subprocesses
exist. Their bounded rendezvous fails after five seconds, cleans up only those
owned children and retains its evidence; the original 15-second process deadline
is unchanged. This deterministic scheduling is not natural-contention or
performance evidence. The original spawn function is restored after each case.
Cleanup records its actions, waits for owned children after SIGTERM, and uses a
bounded SIGKILL fallback before requiring every recorded child to close. It
writes the process receipt before asserting cleanup success. The finalizer is
installed before environment changes or asynchronous server setup, restores the
environment on setup errors, and closes the owned server even if process cleanup
fails.

The selected native cases require LORVEX_HABIT_NATIVE_EXECUTABLE,
LORVEX_HABIT_NATIVE_SHA256 and a dedicated LORVEX_HABIT_NATIVE_EVIDENCE directory.
The runner must check the actual helper/source manifest before execution and
select only test names beginning with "actual native". The seven accepted
baseline tests are deliberately filtered in that follow-up, not counted as new
passes. Protocol captures and the reopened synthetic SQLite account are retained
under the dedicated evidence directory.

### Accepted artifact and execution

The actual gate used the unchanged prepared test file
2a19b8d2e8dabaca878ca72638238cde6ead939ef3c2aabdc4bf2d0a6f0a41dd.
It ran the full-snapshot bridge from
55cd5ef078accf5415042692ef394010c4286f13, with original shared native source
2be39bde11a620145f31fc527126fc670b41630c.

The qualified executable SHA-256 is
c230fb9f9bc7a78a3718823cb1ad46d7a417fdbda25a71c5079e6e4cf32efe92.
Its source manifest SHA-256 is
3a8784df6e36f16436d81ee2dc56eb1b28fa12e3cb1ec7104bfd8901f0b89ef2
and binds 338 native source files. Before the HTTP run, the responsible owner
independently accepted the original 54-test packager result and the exact
ELF/runtime/golden-request and process-closure qualification. The HTTP runner
rehashes those source files, the manifest, helper and SwiftPM resources; it
does not infer success from a generic receipt shape.

The nine cases launched 14 actual helper processes. Both concurrent request
cases forwarded their original stdin bytes exactly; distinct keys exercised
the existing checkpoint retry, and a repeated key produced one committed
effect and its stored response. The archived-habit refusal is an expected
original-engine rejection. No successful response was substituted by a fixture.

The final runner result is
dc7ed281a73994034c6b9e518bfd4e08e3ae94bb77997f4a18404c39b19f6a18;
the raw TAP log is
78694f193c70d90e9a4688382c4970817071a695e70b5867f32dfb9a66efcb07.
All executed sources and artifacts remained unchanged. Every recorded helper
closed, the Node process was reaped with exit zero, no cleanup signal was
needed, and no owned live or terminal descendant remained.

The full receipt, original stdin/stdout/stderr, source snapshots, per-case
process receipts and reopened synthetic SQLite account are retained in
/mnt/development/projects/evidence/lorvex-habit-http-integration-ffe07f-20261204/actual-native1.
The documentation snapshot bound during execution was
5fc388b668a244b25d04adea13f5816d1887eedaa66edb559ab8abfaf1490a98;
this subsequent documentation update records its actual outcome without
changing the executed test or product bytes.

This is functional local HTTP/account/storage evidence on the qualified
x86_64 artifact. It does not establish natural-contention latency, a
large-account deadline, Apple app integration, personal OAuth acceptance,
ARM runtime behavior or a production/TestFlight release.


## Projected HTTP composition (prepared)

A separate test-only composition change is based on integrated source
`a8deb71082ff8223dd3e335982e3804181dc8ca7`. It changes this document and the
existing HTTP fixture only. The accepted native 54 tests, original full-snapshot
HTTP nine, projection differential matrix and performance receipts remain
separate evidence; none is rerun by this preparation.

`LORVEX_HABIT_NATIVE_SNAPSHOT_MODE` has exactly two supported values. Its default,
`full`, retains the original full-request assertions and performs no additional
fixture write or account-capture query. Explicit `projected` requires
`independent_tasks_for_habits_v1`; the fixture never accepts either form
interchangeably.

Before the existing case obtains its cursors or snapshots, projected mode
creates one ordinary independent Inbox task through the actual authenticated
HTTP `create_task` tool. Its generated task ID is the sole expected omission.
The original task creator and schema projector supply the normal UUIDv4,
current schema, omitted optional rich content, null recurrence fields and a
complete canonical row. No
second payload builder or production selection function is used by the
expectation. The first case's existing rich task remains required: the original
omission guard explicitly retains non-null `rich_content`. Every other account
row is expected in the helper input unchanged.

At each real helper's `stdin.end`, before forwarding its exact original buffer,
the test captures the account's raw SQLite entity rows in the original
`entity_type, entity_id` order. The two-request scheduling barrier, original
five-second rendezvous and original 15-second product deadline are unchanged.
For every invocation the assertions require the exact projected scope, the full
ordered version array including multiplicity, and exact serialized wire bytes
for all retained rows. They also require all captured task rows and the seeded
independent task to remain unchanged after the habit operations. Raw account
captures and their hashes are retained beside each actual stdin/stdout/stderr
receipt. The capture is an observation, never a replacement request or response.

All nine existing test bodies remain byte-identical, including their habit
outcomes, authored-note and creation-time checks, account/rich protection,
request receipts, deterministic parallel requests, checkpoint retry and durable
reopen/replay assertions. The original seven baseline tests remain an exact
prefix and are not included in this composition execution.

The owned controller is a scoped adaptation of the previously reviewed HTTP
runner. It binds this integrated source, the qualified `c230fb9f` helper, its
`3a8784df` manifest and the original native/runtime acceptance receipts. It
observes and, on failure, cleans only its recorded fresh process session,
including descendant process groups within that same session. PID identity,
start time and session checks remain required before any cleanup signal.

Preparation and independent source/controller reviews were recorded before the
single actual execution. The accepted composed result is recorded below; the
original preparation receipts remain unchanged. The scope is functional
HTTP-to-native composition, not a new helper build,
natural-contention test, performance benchmark, Apple app or ARM acceptance,
personal OAuth verification, production deployment or TestFlight release.


### Actual projected composition result

The single composed execution finished on 4 December 2026 at 17:22:10 UTC:
**nine tests passed, zero failures, zero skips and zero cancellations**. The
exact integrated base was `a8deb71082ff8223dd3e335982e3804181dc8ca7`, including
the projected canonical bridge and current cloud read fixes. This acceptance is
bound to that source; later product changes need their own interaction review.

The unchanged nine outcome bodies launched 14 real helper processes. Thirteen
returned their original successful protocol responses. The remaining invocation
was the expected archived-habit refusal, followed in the same case by restoration
and successful reuse of the request ID. All 14 helpers closed. The Node process
was reaped with exit zero, no cleanup signal was required, and no member remained
in the owned session. All 17 recorded helper/Node/controller/launch PIDs were
also absent at the post-run check.

Every one of the 14 captured account snapshots was checked against its original
stdin. Each request omitted exactly the single ordinary task created by its
fixture and retained all other rows, with exact payload bytes and full ordered
version arrays. The first case's rich task was retained. Existing assertions
proved protected task/account bytes, original completion/deletion/no-op behavior,
request receipts, checkpoint retry, concurrent duplicate suppression and replay
after SQLite reopen. No successful helper output was substituted.

The phase binds 134 evidence files, 53 Node source files and all 338 original
native source files, plus the helper, manifest and SwiftPM runtime resources.
All bound sources and artifacts remained unchanged during execution.

| Evidence | SHA-256 |
| --- | --- |
| Executed HTTP fixture | `2b9f59c22a6f02626681388f761cdcee3ea7fc124ef2834f57f579183621e3a2` |
| Executed controller | `c38171158c7f81bf777ba1ec523c4d7549583f18e83acc6c71ba1f8854aecb6b` |
| Actual nine-case result | `fa61b7c200526123aa9ef28f67fcaff2706bd33e93ae2d42e99bb7351a5af8b4` |
| Original TAP log | `53e19cbf5dae166a1751a6c2be2661e7acdc65812b3b39729202945f298df9f5` |
| All-capture/source/process verification | `3ec5d87f64b74484dc7dd0dd340057e7d0df17546ec26c51d1e6551977edb692` |
| Independent fixture source review | `a7b6e95cd0d080f702f0cad2b9cc7e6f0baa9d5ced6986cfd5463709f6a92613` |
| Independent controller source review | `6252e7bb554c7962bc3ceba8c9591e45f218aa5c28123fa90fb0c801892eb30c` |

Before execution, source review corrected a new setup assertion that had expected
literal null for optional rich content. Original `optionalRichContentPatch`
returns an empty patch when no rich arguments are supplied, and schema 005 does
not require `rich_content`; ordinary creation therefore omits that field. The
final fixture asserts its exact absence. The non-null authored rich task remains
retained by the original selector. The earlier prepared fixture/controller and
the precise correction are preserved as **unexecuted source history**, not as a
product RED result. No test body or product behavior was changed for this correction.

The execution-bound documentation snapshot is
`0a3aab294acb396498bf4444b4300385dce8bd250fc5260ae8859026511af6f3`;
it is preserved separately before this outcome-only update. Evidence is in the
`lorvex-habit-http-projection-ffe07f-20261204` directory, phase
`actual-native-projected1`, with raw account captures beside each helper's original
stdin/stdout/stderr.

This is local functional composition with synthetic accounts and the qualified
x86_64 original engine. The earlier 54-test native gate, full-snapshot HTTP nine,
projection differential matrix and load measurements are reused as separate
prerequisites. This run makes no new performance, natural-contention, Apple app,
ARM, personal OAuth, production or TestFlight claim.
