# Atomic sync receipt decisions across independent server processes

## Problem and change

The original sync push path read its request receipt before entering the SQLite
write transaction. Two independent HTTP server processes could both observe no
receipt for the same account and request ID. One committed the batch; the other
then hit the receipt primary-key constraint and returned HTTP 500 instead of
replaying the accepted response or reporting the established intent conflict.

Legacy receipt upgrades had a related race: different requests could each read
the old response and independently install a different request fingerprint.
Every caller could report success although only one fingerprint remained.

CloudStore.push now performs the existing receipt lookup, fingerprint decision,
legacy verification/upgrade and remaining validation inside the same original
BEGIN IMMEDIATE transaction as envelope application and receipt insertion.
There is no new transaction implementation, validation engine or retry policy.

The original invalid_batch check remains before the transaction. Within it, the
prior-receipt branch still precedes envelope and expected-version validation.
The exact fingerprint, historical change-sequence verification, error codes,
conditional-write rules, rich-content preservation and account-scoped keys are
unchanged. The existing nested-transaction behavior is retained.

## Real-process verification

The test launches independent OS processes, each running the original HTTP
server with its own CloudStore/SQLite connection against a synthetic shared WAL
database. Each process listens only on a fresh loopback port. All requests pass
through the existing authenticated REST sync endpoint.

For fresh receipts, a test-only scheduling barrier is immediately before the
original transaction. Legacy tests observe the real receipt SELECT without
replacing its result, and pause only while that read is outside a transaction.
A protected read completes normally; the harness never requires simultaneous
entry into an exclusive writer transaction. No SQL, response, clock validation,
HLC or persistence result is mocked.

| Scenario | Verified behavior |
| --- | --- |
| 2, 3 and 4 processes, identical request | One change and one receipt; every caller gets the same accepted response, including the original sequence |
| 2, 3 and 4 processes, different payload/same request ID | One accepted intent; other callers receive the existing 409 idempotency_conflict |
| 2, 3 and 4 guarded writes | One winning change; other requests receive its canonical stale winner; old-client uploads preserve rich bytes |
| Four-process legacy replay | Original accepted response is preserved and the receipt is upgraded once |
| Conflicting legacy expected-version fingerprints | One fingerprint binds the receipt; the others receive 409 |
| Unverifiable legacy receipt | Existing reconciliation refusal with no input or state mutation |
| Lost HTTP response and complete server restart | The committed receipt recovers the original response with no second change |
| Account isolation | Matching request IDs remain independently scoped; neither account can access the other's task |

Each owned child exits cleanly. Every fixture database is reopened and checked
for SQLite integrity and foreign-key violations. Detailed logs and synthetic
database fixtures are retained by setting LORVEX_PARALLEL_EVIDENCE_DIR.

Exact test source SHA256:
7331656b2929f9f19fb37097ca6e64b8d40d6dfc9fb6a615a7b16f8d99be1c27

| Phase | Product SHA256 | Result | Raw log SHA256 |
| --- | --- | --- | --- |
| Original source | c90a39f6b49a4bb1788ab9ae8043393692767b3e447568c73f9a6ae405249d58 | 7 failed / 7 passed; zero skips | d32d680a1a6c548876e6821278ec47c05f29b30f587dfca3668abccc73fd273a |
| Corrected source | 9c056ae88959c51e75ca18559d67ba378bbfc8f815140487c34109bf9487a19a | 14 passed / 0 failed; zero skips | c69d65e19e2c6816248ddf11d31f71503e6df7980676e4da817b312d01dedf5c |

An initial runner-generation SyntaxError occurred before Node or any test
started. Its source and diagnostic remain preserved as a setup failure, separate
from the actual original-source failures above. Test source and assertions were
identical between the actual RED and GREEN runs.

## Limits and compatibility

Replays and invalid-envelope requests now acquire the writer lock. An unrelated
long-held writer may therefore delay them or expose the existing five-second
SQLite busy refusal where the former read/validation path returned earlier.
The busy timeout was not changed. Universal contention latency or error
precedence equivalence is not claimed.

This verifies service processes and durable sync semantics on isolated Linux
data. It does not count as distinct Apple scenes, physical-device roundtrip,
native helper acceptance, a performance benchmark or production deployment.
Ordinary MCP writes already use their original outer transaction, and canonical
workflow commits already recheck receipts inside their final transaction; those
paths were not rewritten.

Base integration: aeeb222e0cf67bf6ffb80889ca21cf04c6d4bcd3.
Operational evidence set: lorvex-sync-push-replay-ffe07f-20261204.
