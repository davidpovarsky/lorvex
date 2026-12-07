# Sync payload compatibility for released clients

The account HTTP transport advertises the native core's maximum payload generation
with `X-Lorvex-Payload-Schema-Version`. Builds through174 send no header; the server
therefore returns the v5 view for an absent header. The current native transport
sends6 for sync pulls, pushes, receipt retries and reconciliation reads.

## Response projection

Only generation006 has a defined projection to005. The frozen entity and operation
inventories are identical after removing the optional
`task.recurrence_release_versions` field. The response adapter removes that field
from a task payload and labels the resulting envelope5. Other known006 entity
shapes, including delete shapes, keep their payload bytes and receive label5.
Entity IDs, operation, HLC, device identity, cursor and pagination do not change.

The projection runs only when serializing `GET /v1/sync/changes` and every winner
inside `POST /v1/sync/push`, including a winner loaded from an earlier receipt.
Canonical entities, immutable change records and stored receipts remain unchanged.
The capability header is not part of a write fingerprint: the same write intent
can be retried by a client with a different read capability.

Explicit capabilities6 and above receive the canonical envelopes. An envelope
from a generation other than006, or with fields not represented by the known006
inventory, is never down-labeled. The original client can retain its future-record
fence for content whose semantics this server cannot safely project.

Malformed, duplicate and unsupported capability headers fail before the store
receives a push. The accepted capability range5…104 shares the existing
`validateEnvelope` upper wire bound in `cloud/store.mjs`;104 is not a new
generation or a claim that its semantics are understood. The capability does not
grant authorization or enable cross-origin access. Sync responses remain
`Cache-Control: no-store` and vary by the capability header.

## Why the released client needs the projection

The released174 core at `3d87d0a59c7666ed87c8b47d233fd918e961726e` defers a
generation6 task update when the same task already exists locally. Its original
`Apply` engine correctly refuses an unknown grouped merge. A newly inserted
forward-compatible row is insufficient evidence that existing tasks keep syncing.

The regression probe uses the exact released core and actual HTTP envelopes.
Before projection, the existing task remains open and retains its prior HLC.
The unchanged compiled probe accepts the projected response, visibly applies
the in-progress status, advances the HLC and preserves the original rich bytes.
No released core source, manifest or migration is changed.

## Acceptance and deployment

`sync-version-compatibility.test.mjs` verifies the complete005/006 inventory,
default and explicit capabilities, fresh and cached winners, immutable receipt
fingerprints, account isolation, unknown-generation fences, duplicate headers,
authorization and browser-origin behavior. The qualified full cloud runner
includes these cases and retains the immutable old-helper refusal checks.

The original native transport tests assert the header on every sync GET and POST,
including retry and restart scenarios. Their Apple execution belongs to the
native application acceptance gate. The released-core durable outbox/restart case is a separate mandatory gate.
Its bound 2026-12-07 receipt records one complete HTTP integration test, four
positive original-core XCTest invocations and the required original006 refusal.
It proves exact historical-envelope identity after a lost reply, so the old
client can reconcile its durable outbox without duplicating a write.

Ship `sync-wire.mjs` with `server.mjs` and the existing complete cloud module
bundle. This change does not require a database migration or rewrite any
released migration or payload005 bytes.

## Reproduce the released-client gate

Create an isolated worktree at the frozen release commit:

```sh
git worktree add --detach ../lorvex-released174 3d87d0a59c7666ed87c8b47d233fd918e961726e
```

Then run the qualified gate with the installed Swift toolchain and accepted current
helper. Use new evidence, scratch and cache paths owned by this lane:

```sh
python3 cloud/verify-released-client.py \
  --released-source ../lorvex-released174 \
  --scratch-path /path/to/isolated-build \
  --cache-path /path/to/isolated-cache \
  --evidence /path/to/new-evidence \
  --current-helper /path/to/accepted/lorvex-cloud-native \
  --current-helper-sha256 ACCEPTED_SHA256 \
  --swift /path/to/swift --jobs 2
```

The runner rejects modified released product sources, package definitions, locks
or escaping source links. It adds only two test files to the frozen worktree and
compiles them with the original production import mode. Compilation itself is not
reported as a test pass: the subsequent HTTP driver requires one actual XCTest
execution in each of its five separate process invocations. It compares packaged
schema bytes, exact helper inputs and compiled artifacts before and after.

The probe invokes the released native Apply, TaskUpdate, HLC, SQLite and outbox
APIs. Apple transport execution remains a separate native gate; this Linux proof
does not claim physical-device UI or personal-account acceptance.
