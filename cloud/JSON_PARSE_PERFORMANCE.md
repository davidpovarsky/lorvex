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
