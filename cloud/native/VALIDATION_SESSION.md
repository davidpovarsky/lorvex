# Invocation-local transport validation reuse

The cloud adapter validates every input envelope before it hydrates the temporary
store. Original Apply validates those same envelopes again. A request-scoped
`SyncPayloadTransportValidation.Session` reuses only the result of the original
immutable-manifest contract validator between those two positions.

## Invariants

- The original preflight stays before hydration, with the same header, duplicate,
  schema, transport-validation and clock-observation order. No validation call is
  removed. Late malformed input still fails before any hydration.
- The original registry computation and explicit-contract test seam are unchanged.
  The optional memo wraps only the implicit immutable manifest. Infrastructure
  errors are not cached, so caller-specific error translation is preserved.
- Keys include all seven SyncEnvelope fields. String fields are UTF-8 `Data`, not
  canonically equivalent Swift String keys. Schema version is the original UInt32.
  A raw-byte difference, including Unicode spelling, cannot reuse another result.
- The session is task-local and explicitly installed again on the GRDB writer
  queue. It contains no database, account, HLC, foreign-key, Apply, action, outbox,
  or result state. All original stateful checks still run.
- A mutex protects lookup/insertion. Original validation runs outside the mutex.
  Nested scopes restore their predecessor. Separate invocations create separate
  sessions, including simultaneous requests for the same account.
- The adapter caps entries at its input envelope count and retained key/diagnostic
  bytes at 32 MiB. Dictionary/Data bookkeeping is additional memory. A full or
  disabled budget performs normal validation; it never rejects input.
- The adapter clears the session immediately after hydration and on every throwing
  exit. Action and outbox processing run outside the session. Ordinary app calls
  without an explicitly installed session use the original uncached path.

## Focused verification (Linux, 2026-12-04)

The source baseline is 69547eb4e525590958e7e0afcc81bf4847325d99. Its original
core closure matches the owner source 0c800311 before the separately reviewed
performance deltas. This is a Linux cloud-helper check, not Apple acceptance.

- Native helper: 23/23 tests passed, including seven new key-byte, budget,
  rollback, concurrent-session, nested/throwing-scope and rejection-precedence
  cases. Earlier fixture-only failures are retained in the evidence.
- Actual gateway/helper: 26/26 tests passed, no skips.
- Sealed baseline versus candidate: 19/19 full-snapshot differential cases passed.
  Eighteen compare the entire stdout and stderr bytes. The remaining historical
  add-dependency case validates its original wall-clock `created_at` against each
  execution interval, then normalizes only that newly generated field. Other
  output, mutations, clocks, errors and process status remain identical.
- Baseline helper SHA-256:
  `aba3788f4f4fb6113724dfeff2aa1fd26bc0bdd86b710275462a2d09d3db7146`.
- Candidate helper SHA-256:
  `48316cdaf3b82952f79cc36ae1f558fe70763c7225948b934dda639f9e881dd1`.

The existing 15,000 ms deadline is unchanged. Fixed synthetic input, same GCP
host and original helper protocol were used; these are host observations, not
physical-device benchmarks. The accepted 24-hour campaign was not rerun.

| Full-snapshot case | Baseline | Candidate | Candidate outcome |
| --- | ---: | ---: | --- |
| 5,000 tasks, one task tombstone | 12.345 s | 11.403 s | Pass |
| 10,000 tasks, one task tombstone | Deadline | Deadline | Open |
| 5,000 tasks, checklist for every task | Deadline | Deadline | Open |
| 10,000 tasks, checklist for every task | Deadline | Deadline | Open |
| Malformed final task in 10,001 envelopes | 4.251 s | 4.828 s | Same early NativeError |

Peak RSS was sampled from the owned helper process. For malformed-last input it
was 72,492 KiB baseline and 93,032 KiB candidate. For the 20,001-envelope dense
input it was 97,128 KiB baseline and 126,072 KiB candidate, both interrupted at
the original deadline. The bounded memo trades measured memory for reduced
repeat parsing. It does not close the general large-account performance gate.

The evidence set includes build7 dispatch/source hashes and native log,
validation-correctness-results.json, validation-exact-differential.json and raw
per-case outputs, validation-{baseline,candidate}-memory.json with identical
frozen input hashes, mixed-validation-bound-probe.json, and the original
validation-session-edit-proof.json. Original failures and immutable baseline
artifacts are retained. No production database, deployed helper, SDK pin or
Apple build changed in this scope.
