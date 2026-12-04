# Canonical cloud snapshot projection

The cloud gateway still uses the original Swift Apply, Workflow, and Outbox
engine for every canonical lifecycle operation. The optimization reduces the
payloads sent to that engine when other task roots are provably independent.
It does not create an alternate task, recurrence, sync, or rich-content engine.

## Eligibility and preserved state

Projection is considered only for start, pause, complete, cancel, and reopen.
Reads, searches, exports, dependency mutations, and deletion retain their
existing paths.

The initial protocol `independent_tasks_v1` requires an account containing only
tasks, lists, preferences, reminders, and checklist items. Any other kind, any
future schema, any task tombstone, or any recurrence/lineage metadata on any
task selects the original full snapshot. An unresolved child owner or an
ownerless child tombstone also selects the full snapshot.

All lists, preferences, reminders, and checklist items remain in the snapshot.
So do the target task and every task referenced by a retained child. Only
current-schema plain inbox tasks that pass the conservative omission allowlist
can be removed. The allowlist reads the existing immutable payload contract;
larger or unusual text, rich documents, custom lists, unknown keys, malformed
fields, and ambiguous lifecycle values remain for the original native validator.
The allowlist is deliberately narrower than the canonical product's accepted
input language.

Every original account envelope version is still sent, in its original order.
The helper observes this complete sequence, including repeated versions, before
hydration. This preserves the HLC counter advancement as well as the full
account high-water mark used for a detached future-clock retry. Sending only
the maximum clock would not preserve the original sequence semantics.

The helper acknowledges the scope in its response. A missing or different
acknowledgement fails before any cloud entity, audit, or request receipt is
committed. Account selection, optimistic account-cursor retry, the atomic
transaction, idempotency fingerprint, output validation, and stale-winner
rollback remain unchanged.

## Focused verification

The original core's native suite passed 15 tests. Gateway verification passed
15 tests without skips when the actual helper was configured. The latter
includes exact full-versus-projected envelope/result equality for lifecycle
actions, no-ops, reminder/checklist state, rich text and Unicode, malformed
unrelated records, full-account future-HLC retry, cross-account isolation,
concurrent unrelated writes, receipt replay, and old-helper rejection.

An adversarial future-clock differential initially exposed a projected retry
using only the retained task's clock. The implementation now retains the
complete account maximum for that retry, and the same differential passes.

The six previously failing plain-account cases were rechecked using the
original synthetic large-account recipe, with its production **15,000 ms**
helper timeout unchanged. Added checks confirmed byte-identical unrelated
entities, one receipt per operation, replay without another helper invocation,
account isolation, SQLite integrity, and an actual close/reopen with identical
logical database hashes.

| Task count | Actions | Helper input | Helper wall time | Timed operation and task-count check |
| --- | --- | --- | --- | --- |
| 5,000 | start, pause, complete | 191,634–191,662 bytes | 307–346 ms | 781–856 ms |
| 10,000 | start, pause, complete | 381,635–381,663 bytes | 428–557 ms | 1,329–1,830 ms |

The historical full inputs were approximately 6.98 MB and 13.97 MB and all six
operations exceeded the original helper deadline. The regression run passed
6/6 with zero helper refusals, six receipt replays, and six isolation refusals.
Fixture creation is not counted as test credit.

These measurements are from synthetic Linux x86_64 testing. They establish the
eligible plain-account improvement, not production latency or a general result
for mixed accounts. Accounts that take the conservative full fallback still
need separate performance investigation. The gateway also still scans the
account to prove eligibility, and transfers its complete clock sequence.

## Build and rollout

Build the helper using `cloud/native/build.py`, then run the cloud boundary
tests with `LORVEX_CANONICAL_CORE_EXECUTABLE` pointing to that build. A helper
binary is specific to its target architecture; an x86_64 test bundle is not an
ARM deployment artifact.

Deploy the new helper and its verified resource bundles before enabling the
new gateway adapter. Legacy full-snapshot requests remain supported. The new
adapter must never be paired with an older helper that ignores the projection
metadata; the acknowledgement check intentionally rejects that pairing.
Rolling the adapter back to full snapshots remains compatible with the new
helper.

The Apple repository-wide static gate was attempted on Linux and did not pass:
its macOS packaging probes require tools such as `ditto`, `xattr`, and the
Apple plist tool, and a Swift probe did not inherit the toolchain path. This is
recorded separately from the passing cloud/native checks; it is not claimed as
a passing Apple release gate. Existing Apple release ownership and production
services are unchanged by this patch.
