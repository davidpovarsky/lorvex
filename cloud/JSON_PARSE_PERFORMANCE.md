# Hydration-scoped original JSON parsing

## Result and scope

The original native packaging gate passed all 79 selected XCTest methods on
`51f250ab6bd36ca7de627848443cc95e562e07a4`. A separate packaged-runtime
call returned the exact original task output under the unchanged 15-second
deadline. Four matched full-snapshot observations then showed a scoped benefit:
the 5,000-task call was 14.18% faster, with byte-identical output, and the
10,000-task candidate completed while the prior helper timed out.

The 10,000-task candidate took 14.452 seconds in that single observation.
This leaves little margin. General large-account performance remains open;
these observations do not establish a latency distribution or production SLA.

This change adds one retained parse result around the existing pure JSON parser
only while the native executor hydrates its ephemeral store. The original
parser body and all original Apply, validation, clock, database and action calls
remain unchanged. No Node parser, replacement sync engine, persistent result
cache, snapshot omission or timeout change is introduced.

## Exact behavior and lifetime

The key contains the input's exact UTF-8 bytes, including differences between
canonically equivalent Unicode strings. A cached parse failure remains distinct
from JSON null. Parsed values contain Swift value types; callers retain their
normal copy-on-write isolation.

At most one input of 65,536 bytes and its parsed value is retained. A larger
input executes the original parser without retention. The byte limit bounds
the input key, not all parsed allocations or object overhead. Computation
happens outside the mutex; a finished session cannot be populated by a
computation that began before release.

The session is installed synchronously on the existing GRDB writer queue
around hydration. Nested scopes restore their predecessor. A defer clears and
permanently disables the session on return or throw. Another dispatch queue
does not inherit the task-local scope. Transport preflight, error precedence,
account receipt/checkpoint commits, HLC rules, action execution, output
validation and all original stateful Apply checks remain in their prior order.

## Correctness and artifact evidence

The original, unmodified packaging program executed the previous 67 native
methods plus 12 new public-API cases: 79 passed, with no failures or skips.
The additional cases cover exact Unicode and numeric representations,
negative zero, duplicate keys and discarded over-depth values, malformed
input, nil versus JSON null, the input-size boundary, value isolation,
nested/throwing scopes, terminal release, concurrency and original Apply
validation with transaction rollback.

These public cases do not expose a private hit counter or independently prove
the private retention mechanics. Exact one-entry storage, atomic key/value
pairing, release and task-local isolation also have separate source reviews.
No testable import, public cache-injection API or diagnostic API was added.

| Evidence | Exact binding |
| --- | --- |
| Compiled source | `51f250ab6bd36ca7de627848443cc95e562e07a4` |
| Compiled tree | `69dc9a5b8050a6ce0c40609071096beae06dcc72` |
| Native79 gate receipt | `ff765bebe2361ec7fcfa634eea7eb732e62158a22fcede6676e208b759627821` |
| Native79 helper | `d2c9109319818778906a21a208a3331a237f533085f5dd100215e718b1add3e5` |
| Native79 source manifest | `00d1066e7aeab0fc2522c41e4e48fca3c8ce60ce4a37816dd92541490ebca879` |
| Packaged-runtime receipt | `b95e2072409573fe5ec65d5c9aada1bb7cbc82817ebe5a5bfe54af1032eca21f` |
| Four-observation receipt | `4836d5a18dd808b718b8600f24f3119e3a88a8ce25d9cb6cee3f015423bfc5a6` |
| Independent terminal check | `7ffe621da02489a1e8d09e9b66bf4bac173949b98d9a0f1904a927b3fd33c759` |

The original task runtime output matched the previously accepted golden bytes.
All 340 manifest-bound native files and all 614 dispatch inputs were checked
around the native gate. Test, source, artifact, helper-runtime and measurement
receipts remain attributed to their actual executed source. A later prose-only
commit does not rename that execution.

## Matched full-snapshot observations

The frozen synthetic fixtures contain 5,000 or 10,000 ordinary tasks and one
tag. Both variants receive the same complete input, without projection or
omitted clocks, through the original canonical native transport. The baseline
is native67 helper `2f3dc699a626fcdebc94189bd074e91d0141187fb41c840b229e49a5580f6a00`;
the candidate is native79 above. The manifest delta is limited to the parser
entry wrapper, the new session and its hydration boundary.

Each row is one observation on the same shared Linux x86_64 development host.
The order was old 5k, new 5k, new 10k, old 10k. CPU, memory and I/O pressure were
recorded; there was no requirement for an otherwise idle host. The original
15,000 ms helper deadline, input limits and output limits remained unchanged.

| Full snapshot | Prior native67 wall time | Memo native79 wall time | Sampled helper RSS, old/new |
| --- | ---: | ---: | ---: |
| 5,000 tasks + one tag | 8,573.310 ms, success | 7,357.876 ms, success | 72.32 / 73.73 MB |
| 10,000 tasks + one tag | 15-second timeout; 15,215.731 ms transport wall | 14,452.438 ms, success | 108.10 / 110.17 MB |

Wall time includes the original transport call. The separately recorded
spawn-to-close interval begins after spawn returns. The reported RSS is the
maximum observed in approximately one-second samples, not an exact peak.
MB uses decimal bytes.

Both pairs have exact stdin identity: 6,979,521 bytes at 5k and 13,969,521 bytes
at 10k. The successful 5k pair has exact raw stdout and stderr equality, with
no normalization. The old 10k call is censored at the original deadline; it
produced no completed output, so no completed-output equivalence or precise
10k speedup is claimed. The candidate's inclusive 10k wall time is only about
548 ms below 15 seconds.

All measured helper processes closed. The old 10k helper received the
transport's original timeout SIGKILL; controller cleanup introduced no
additional signals or errors. A later independent check found no remaining
owned supervisor or session members.

This measurement covers native full-snapshot hydration and task execution.
It does not measure the CloudStore account checkpoint, HTTP gateway, UI,
Oracle host, ARM execution, cold starts, all graph shapes, dense recurrence,
or a production latency distribution.

## Inactive overhead and preserved negative evidence

An exact original-parser comparison on small inactive calls measured about
42.5 ns additional time per call in a one-million-call scalar workload,
approximately 11.9% of that tiny parser workload. This cost remains explicit;
the full hydration measurements above are the observed benefit.

A later atomic fast-path-hint experiment did not establish a small-call
improvement. Its source and both measurement receipts remain preserved, and a
normal follow-up commit restored the original candidate tree byte-for-byte.
The final implementation contains no process-wide active-scope counter.
Larger inactive scalar samples varied; no general inactive-path improvement is
claimed.

Earlier performance failures remain separate. In the earlier HLC/native67
four-call observation, the new 5k call and both 10k calls reached the original
15-second timeout. A later instrumented 5k call completed in 8.822 seconds,
with output matching the earlier successful helper, and attributed 21.14%
inclusive CPU samples to JSON parsing. That profile motivated this change;
it did not prove HLC formatting caused the earlier timeout.

The original PendingInbox drain still calls Apply for every replayed envelope,
and the existing full-resync helper exports live rows. Neither is an equivalent
incoming bulk importer that can replace original validation and repair.

The qualified prior helper, native67 source and runtime receipts, and its
independently restored Products remain preserved. Native79 correctness and
these scoped observations are accepted evidence for this change; robust 10k
margin and broader large-account performance remain unfinished work.


## Successor: direct JSON runs and canonical HLC parsing (2026-12-05)

The successor starts at source `42b470109bbc5c2f16fda80a7e362dfcab9442bf`,
the documentation-only successor of the original memo candidate. It retains
the single-entry scoped cache, original hydration and Apply order, conservative
snapshot selection, original task engine, storage and wire protocols.

Two narrow production changes reduce repeated work:

- An unescaped JSON string returns the same strict Foundation UTF-8 run decode
  directly. It no longer creates a scalar buffer and traverses the decoded
  string again. Escaped strings enter the original scalar/escape implementation
  at their first backslash, with the same previously decoded prefix. Control,
  malformed escape, surrogate, depth, number and trailing-input rules are
  unchanged. No lossy decoder was introduced.
- Canonical HLC inputs take a fixed-width ASCII path in `parse` and
  `parseCanonical`. Exactly 13 decimal digits, an underscore, 4 decimal
  digits, an underscore and 16 lowercase hex bytes must be present. The fixed
  widths bound both numeric accumulators. Every other input runs through the
  original parser and its original typed errors, normalization and refusal
  order. The existing formatter and clock/state rules are unchanged. Removing
  the new helper and two early-return lines restores the prior `Hlc.swift`
  byte for byte.

### Apple source qualification

The combined source passed **91/91 XCTest methods**, without failures or skips,
on the shared Mac2 host: the original 79 plus eight string controls and four
HLC compatibility controls. This is a qualification of the original canonical
source and native adapter on Apple; it does not substitute for Linux packaging,
whole-app UI behavior or current TestFlight acceptance.

The new string controls cover exact UTF-8 values, composed/decomposed text,
multilingual runs, escapes and surrogate pairs, every unescaped control,
malformed/truncated escape boundaries, long runs on both sides of the memo
limit, nested-container syntax, 512 deterministic independently encoded strings,
and malformed raw UTF-8 at the original native request decoder boundary.

The first new baseline control exposed existing Foundation run behavior:
U+FEFF at the beginning of an unescaped run is consumed, including after an
escape, while an escaped `\uFEFF` remains a scalar. The source optimization
preserves that behavior. The initial failing control remains in the evidence;
explicit run-boundary controls subsequently passed on the original source.
This optimization does not claim to repair that existing behavior.

The HLC controls retain a test-only oracle based on the original parser.
They compare 50 canonical/noncanonical/error/Unicode vectors, all 10,000
counter values at four physical boundaries, every ASCII substitution at every
one of 35 canonical byte positions, Unicode substitutions, and 2,048
deterministic canonical/Codable values. The prior 50-method HLC qualification
remains attributed to its original source and was not relabeled as a new run.

The Linux-native manifest has a CryptoKit shim target which conflicts with
Apple's system CryptoKit. The Apple verification package links the same
canonical source files and uses the system CryptoKit, as the original Apple
package does. Its schema, migrations and payload contracts have exact original
resource bytes. The production package manifest was not changed. An initial
dangling resource-link failure was retained; only the affected Apply control
was retried after materializing the original resources, then the combined
91-method gate passed.

| Evidence | SHA-256 |
| --- | --- |
| Apple combined 91-method receipt | `4114153c7f8ee4d194a8db94c725c0b1244d36f2ef35e43b7b9b835823f09200` |
| New JSON parser source | `6dfbee44e587455528fd1480a626fe88e06a17ea2bc215a3cbffe2dcfc2886e3` |
| New HLC source | `94c0924be77c00e0f861f7cff57f09b04e462639f2d1d4c65f9d224136be261f` |
| Apple combined helper | `d65c3007a1c5802d92778d6ac58245877803800825b77521f8060a51c5fc5568` |
| Parser-only paired observation receipt | `b1c6312f73b7dc0afbc5e1437516c1c64767cb68113a13c4efc6ae604691f1d7` |

### Isolated parser contribution on Apple

Twelve completed observations interleaved the original memo helper and the
parser-only candidate, three per variant at each workload size. They used the
same frozen complete request fixtures and original `runCanonicalProcess`
transport. Its 15,000 ms deadline and byte limits were unchanged. There was
exact raw stdin, stdout and stderr equality for both sizes; no output
normalization was used.

| Full snapshot | Original memo median | Parser-only median | Candidate range | Median decrease |
| --- | ---: | ---: | ---: | ---: |
| 5,000 tasks | 2,144.980 ms | 1,807.087 ms | 1,630.947–1,819.536 ms | 15.75% |
| 10,000 tasks | 4,034.748 ms | 3,353.559 ms | 3,325.729–3,767.253 ms | 16.88% |

These observations cover this shared Apple environment. They are not estimates
of the prior Linux helper's absolute runtime or production tail latency.
An earlier first baseline invocation reached the original 15-second deadline
at 5,000 tasks. Its next 10,000-task observer hit an outer supervisor timeout
and did not yield a completed transport receipt. Both observations remain
preserved separately; no cause or improvement percentage is inferred from
them. Later instrumented CPU samples are also separate from this timing table.

The combined Linux package gate and repeated original Linux transport
qualification are pending at this source checkpoint. They must establish the
actual margin below 15 seconds before this work can close large-account
performance. Prior 24-hour evidence and previously accepted native/HTTP
receipts remain unchanged and source-bound.

### Original Linux qualification and first repeated successor series

Published source ba6674b3b39db96519c1d7025f7419c6fcd7589c passed the
original, unmodified Linux packaging program: **91/91 XCTest methods**,
zero failures or skips, in 64.531 seconds of XCTest runtime. All 340
production input hashes and the source revision in the packaged manifest
were checked. The original native79 reference remained byte-identical.
The Apple verification manifest was not used for Linux packaging.

| Evidence | SHA-256 |
| --- | --- |
| Original Linux 91-method gate | 5198cd7133ed06621d8767474eabdb7964b7bca2a422162414644d8bb47751ad |
| Packaged Linux helper | e222832c16436b6d8815dce94912976003fbdd8647f9674447465bb4e8a89af7 |
| Packaged source manifest | ecb9505a96c30b158ee4994e2edcad0b52948529f702b92c3f90b66ace2d8bd4 |
| First repeated Linux full-snapshot series | 6cf7e168a745531bab67451331a7c8696eaea2b77b32ed86246a3bf723d8c076 |

Two earlier Linux attempts refused relocated Clang module-cache paths before
running any tests. Their receipts are retained separately. Fresh owned module
and build-output caches resolved the location issue; no production manifest,
compiler setting, test expectation or original dependency changed. All
staging and compilation used private RAM directories on the authorized Linux
development host after Apple source qualification.

The first repeated Linux series **did not meet the performance requirement**.
Twelve calls interleaved three original native79 and three combined successor
observations at each size. The original 15,000 ms transport deadline, complete
input, request size limits and action stayed unchanged.

| Workload | Native79 reference | Combined successor ba6674 |
| --- | --- | --- |
| 5,000 tasks, three calls | 3 successes; median 8,645.776 ms | 3 successes; median 8,688.481 ms |
| 10,000 tasks, three calls | 3 original-deadline timeouts | 1 success at 14,768.829 ms; 2 original-deadline timeouts |

The 5k median was 0.49% slower; this series does not establish a Linux speedup.
All six completed 5k calls have exact raw stdout, stderr and input equality.
No completed 10k reference/candidate pair exists in this series, so it does
not establish 10k completed-output equivalence or a precise 10k speedup.
The single successful 10k result is insufficient margin and remains explicitly
unaccepted. All sampled helper processes closed, including the original
transport's SIGKILL on timeouts.

The later Apple HLC-only series is also retained without a speedup claim:
12 observations yielded 7 completions and 5 original-deadline timeouts across
both variants. Completed pairs matched in raw output, but variability prevents
a causal HLC speedup or reliable current-Mac margin claim.

The first Linux source, fixtures, native products, logs and negative evidence
were sealed as a 27,963,920-byte archive with SHA-256
8be71194b6f81b385e154f0b075455c6596811b9bd654572cc5c703c80409f79,
uploaded through the existing encrypted Development Archive and restored to a
new path with identical SHA-256 and byte count. Original products and the
accepted 24-hour evidence remain preserved.

### Follow-up: remove redundant version comparison parsing

The next narrow change removes canonical numeric parsing from
compareVersionsWithFallback. Its original raw UTF-8 comparison body now
handles every input. For two canonical versions, fixed-width decimal segments
have identical numeric and byte ordering, followed by the same lowercase-hex
suffix byte order. Every other input already used raw UTF-8 comparison.
Thus the former parsing, validation and allocation work could not change
this function's result. The canonical-preferring reconciliation policy,
HLC parsing, validation, typed errors, formatting and operational clock rules
remain unchanged.

Four new controls use a frozen copy of the original comparator. They cover the
192-value canonical boundary matrix, all 10,000 counter values and carries,
malformed and Unicode pairs, all 128 ASCII substitutions at all 35 positions,
long tainted versions and the deliberate distinction between raw ordering and
canonical-preferring dominance. The new controls first passed 4/4 on unchanged
ba6674 on Mac1; receipt
63b9b5ef37f95feaf06affb9512dac4def12d1bad4e199dcf8d0d571df21bad4.

The changed source then passed all 24 focused Apple methods (HLC compatibility
and comparison, lifecycle, and dependency/operation behavior), with zero
failures or skips in 4.202 seconds. Receipt:
35993e022778e8d233ac2ddf011dc649fb7ab0525128a72a733a0d6e5da161ec.
The earlier attempt failed before any XCTest because macOS refused a compiler
process spawn; its receipt98a5e416e9e70e536124a3b759431777133cb03b88cb564cf10d1ef7f2fd09a4
is retained. The same source and expectations passed after the affected
incremental operation was retried through the existing authorized route,
without changing system limits. This is Apple core qualification only.
The original Linux95 package and repeated large-snapshot margin remain pending
at this follow-up source checkpoint.


## Profile-directed rollover hydration preflight (2026-12-05)

Published comparator source 388f2bb passed all 95 original Linux package tests.
Its repeated whole-snapshot margin still failed: all three candidate and three
reference 10,000-task calls timed out at the unchanged 15,000 ms deadline.
Six completed 5,000-task calls had identical raw input/output; candidate median
10,979.185 ms versus reference 12,646.770 ms was 13.19% lower. No 10k equality,
safe-margin or release claim follows from that series.

A separately recorded, child-only CPU profile of the frozen synthetic helper
stopped at its own 15-second diagnostic ceiling before a response completed.
About 1K samples, with zero lost samples, identified full task materialization
inside rollover reconciliation as a cost. Production deadlines and profiling
policy were unchanged; partial profile timings are excluded from acceptance.

The new production delta prepends one cached SQL existence query to
TaskRolloverReconciliation.reconcileDescendants. No parent means the original
empty result. A parent with no successor pointer and no row whose spawned_from
equals its ID cannot enter the original tombstone branch or nonempty descendant
loop. Those cases avoid materializing 35 task columns and ordered EXDATE JSON.
Every possible child or successor pointer, including an absent/tombstoned child,
runs the original full body byte-for-byte. Validation, typed repair obligations,
savepoints and transaction boundaries remain unchanged. Only SQL is prepared
once; no result or task data is cached.

The authoritative schema's macOS SQLite query-plan diagnostic uses the parent
primary-key index and existing covering idx_tasks_spawned_from index. It adds no
index or table scan. That diagnostic is distinct from actual Swift/GRDB behavior
qualification. Removing the 17-line addition restores the former file exactly:
7cca88a41773ea33696dcdbff6b0ab542aa1dd7d56e128c2bbb92c3a83adf76c.

Four new public original Apply/repair controls passed on unchanged 388f2bb first
(0.501 seconds, receipt19b12521a47168a1214061b0a888e59c247de00b7b362f8a4683fa993c25d3c7).
They cover ordinary task rebinding and independent stores; late descendants with
no parent pointer; savepoint rollback and fresh reads; older/newer tombstones;
and preservation/reroot of causally advanced descendants. Changed source then
passed these4 plus lifecycle9, operations/dependencies7 and cached-statements4:
24/24, zero failures/skips, 2.892 seconds. Apple receipt f4d5830f77cc047ef27ddb2520e7e39e481826fd5eedc58b9ead226ce032932a.

Original Linux packaging and repeated whole-workload measurements for this delta
remain pending at publication. Prior accepted 24-hour evidence remains attached
to its original source. These core controls do not establish UI or release acceptance.

## Upstream219 qualification on current x86 and ARM products (7 December 2026)

Upstream219 changes the original Apply, recurrence, row loading and clock paths.
Therefore the earlier e7f5737 timing acceptance cannot establish the performance
of the new product by source equivalence. The earlier accepted measurements and
all their failures remain attached to their exact source.

The same frozen complete 5k and 10k fixtures were recovered and verified against
the preserved e7f5737 acceptance archive. They contain 5,001 and 10,001 envelopes,
respectively (tasks plus one tag). The original observer is unchanged and calls
the current original `runCanonicalProcess` with its default 15,000 ms deadline.
It records actual serialized stdin, raw stdout/stderr, child termination and
the host conditions. No old baseline or 24-hour soak was repeated.

| Current product / host | 5,000 tasks, three calls | 10,000 tasks, three calls |
| --- | --- | --- |
| x86_64 helper 846d694b, shared GCP development host | 6.103 / 7.061 / 6.481 s, all completed | 14.629 / 14.606 s completed; third original-deadline timeout |
| ARM64 helper c4e66ca6, isolated user staging on Oracle | 4.254 / 4.188 / 4.120 s, all completed | 8.618 / 8.636 / 8.554 s, all completed |

The ARM native product is qualified for this scoped workload with margin below
12 seconds. This is userspace execution in an isolated account; no production
service, database, credentials or configuration was written. The current ARM
and x86 product manifests bind the same 354 source inputs and dependency lock,
also equivalent to integrated 4a5c437.

The x86 result remains **unaccepted for repeated deadline margin**. Its third
10k call reached the original transport timeout, produced no output and received
the original SIGKILL. The 15.209 s transport wall includes the original transport
overhead. CPU pressure avg10 rose from 1.71 to 23.80 during that call, with about
13.65 s of sampled helper CPU. This observed contention does not prove that the
entire difference is environmental, or erase the preceding 14.6 s completed
calls. Broader shared-host margin remains tracked in Asana 1221238627934157.

All successful current outputs are byte-identical across x86 and ARM for each
workload. Comparison with the historical completed output finds exactly one
additional response field, `result.task.recurrence_release_versions: []`.
The actual emitted envelope, its payload bytes and clocks are unchanged.
Raw historical output equality is correctly false; no normalization hides it.

Exact fixture, observer, transport, helper, receipt hashes, all six attempts per
architecture, and the scoped limitations are recorded in
`validation/20261207-upstream219-full-snapshot.json`. This is not a new general
speedup claim, SLA, dense-graph coverage, gateway benchmark or whole QL12 pass.

A bounded child-only userspace CPU profile subsequently captured 822 samples with
zero lost samples. The stripped accepted helper and original unstripped symbols
share build ID 0ce6f4a74ec44c5405ed1e21e6b1148ac9e51a85. Hydration accounts
for 67.40% inclusive samples; contract validation 21.17%, JSON parse-session
parsing 15.21% and task insert 14.96% are overlapping descendants. These values
are not additive elapsed timings and the profiled call is not an acceptance
measurement. Actual output matched the frozen completed 5k output.

The original upstream TaskSyncRow.canonical path accounts for 4.26% inclusive
samples. The existing local HlcSyncFastPath adapter came from 936ca37e and is not
in upstream 428223e; it must not be described as an upstream implementation. No
parser, formatter, comparator, task-row implementation or runtime setting was
changed during this diagnosis. One profile does not establish a safe complete
fix for the shared-host deadline margin. Exact counts and source provenance are
in validation/20261207-upstream219-cpu-profile.json.


### Encrypted retention of the upstream219 measurement and profile

The frozen workload files, original observer/controller, all six x86 observations
(including the original 15-second timeout), ARM result, exact raw-output
comparison and own-child CPU profile are now sealed with the matching unstripped
binary and exact source archive. Managed immutable encrypted put/get and actual
extraction verified all 60 file hashes, sizes and modes on 7 December 2026 at
16:21:00 UTC. A first bounded SCP transfer stopped before any upload; its partial
file and failure receipt remain preserved. No source or original artifact was
deleted, and no measurement deadline was changed.

Archive identity and restore evidence are in
`validation/20261207-upstream219-performance-archive.json`. The existing x86
failure remains open. Any subsequent isolated optimization is a different
candidate and needs its own functional parity and original-deadline observations.
