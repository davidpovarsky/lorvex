# Hydration-scoped original JSON parsing

## Scope and acceptance status

This candidate is allocated from f9fadc7f277d12ced81a696e7b997a9f5766f1a0.
It adds a single-entry memo around the existing pure JSON parser only while the
existing native executor hydrates its ephemeral store. The original parser body
and all Apply, validation, clock, database and action calls remain unchanged.
The initial source checkpoint is not a test result or a performance acceptance.

The parser's return value contains only Swift value types. The memo keys the
exact UTF-8 bytes, including canonical-equivalent Unicode distinctions. A
cached syntax failure remains different from JSON null. Nested synchronous
scopes restore their predecessor, and terminal release clears and permanently
disables retention. The original queue must install its own scope; unrelated
dispatch queues do not inherit it.

At most one input of 65,536 bytes and its parsed value is retained. Larger input
always runs the original parser without retention. The byte limit applies to
the raw key; the parsed value and object allocation overhead are additional and
must be measured. Computation happens outside the mutex. A finished session
cannot be populated by a computation that started before release.

The session begins and ends inside the existing GRDB writer transaction,
around hydration only. Transport preflight, error precedence, account snapshot
receipt/checkpoint commits, HLC rules, action execution and output validation
retain their original behavior. No persistent or global result cache is added.

## Evidence motivating the candidate

The previous full-snapshot four-call observation remains negative: the new
native67 helper timed out at the original 15-second limit on one 5k sample, and
both original/new 10k samples timed out. A separate instrumented 5k call later
completed in 8.822 seconds with raw output identical to the earlier successful
original helper. Its 700 CPU samples attributed 21.14 percent inclusive to
JSONValue.parse. This is a hotspot observation, not an uninstrumented speedup
claim or proof that the earlier timeout was caused by the HLC formatter.

The original PendingInbox drain still invokes original Apply for every replayed
envelope; the existing full-resync helper exports live rows. Neither supplies an
equivalent incoming bulk import that can replace validation and canonical
repair behavior.

## Required verification

The focused native cases cover exact Unicode bytes, number-literal types,
negative zero, duplicate keys and discarded over-depth values, malformed
escapes, nil versus JSON null, the fixed input boundary, single-entry eviction,
copy-on-write value isolation, nested/throwing cleanup, terminal release,
independent values on other queues, concurrent access, and stateful original
Apply plus transaction rollback. The one-entry mechanics and task-local queue
boundary are separately source-reviewed. The original packager disables
testable imports; these cases use only public APIs and add no public cache
injection or diagnostic seam.

The original native packaging gate and these additional tests must execute on
the exact candidate. Full-snapshot differential cases must preserve successful
raw outputs and original rejection behavior. Matched frozen 5k/10k observations
retain the original 15-second deadline and report RSS, actual contention,
timeouts and completed outputs separately. The inactive entry wrapper also
requires a measured overhead check against the exact original parser.

The existing qualified native67 binary, source manifests, raw receipts and
independently restored Products remain preserved. No general large-account,
Oracle, UI, release or ARM acceptance is implied by this source candidate.
