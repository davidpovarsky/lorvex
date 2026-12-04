# Original Swift habit command: cloud bridge

## Status and release gate

This change prepares the existing cloud gateway to execute complete_habit and
uncomplete_habit through the original Swift habit command. It does not implement
habit state transitions in JavaScript.

The new bridge has 20 focused transport/HTTP checks and six unchanged task-bridge
checks passing on the source described below. Successful habit execution by the
new shared Swift command is still a separate required gate. Authored protocol
fixtures are not evidence that this native command has executed.

The current immutable task helper correctly refuses the new habit commands.
Deploy the bridge only with the compatible original Swift helper after its
successful end-to-end checks; this commit alone is not a release acceptance.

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

Remaining gates are the actual shared Swift habit implementation and affected
app checks, the composed HTTP-to-native success path, and separately scoped
large-account projection and deployment acceptance. Existing full-snapshot
limits, physical-device gates, OAuth owner actions and production release
restrictions remain open.
