# Cloud list counters: the original public read contract

Date: 2026-12-04 (UTC).
Base: `7e73d86f0ade74e7239edd2ec586b0140c4032ed`.
Branch: `fix/lorvex-list-counts-20261204`.

## User-visible result and source authority

The original Hanlin host publishes three camelCase list counters in both
`list_lists` and `get_list_detail`. The cloud previously returned the stored
or virtual list metadata without deriving these values. A future stored payload
could also supply stale values under those reserved response keys.

Both cloud read routes now add the following counters to each returned list:

| Public field | Original task membership |
| --- | --- |
| `openCount` | Same list, not archived, status `open` or `in_progress` |
| `completedCount` | Same list, not archived, status `completed` |
| `totalCount` | Same list, not archived, every status |

There is no due-date, planned-date or availability predicate. Deferred open work
still counts. Completed, cancelled and Someday tasks enter the total; archived
tasks do not. Detail counters are computed from the complete current task
collection before the actionable working-set filter and before pagination.
For example, the HTTP fixture has five actionable, three completed, one
cancelled and one Someday task: a two-task page still reports counters 5/3/10,
and an offset beyond the page end reports the same counters.

These semantics come from the existing sources:

- `apps/apple/Sources/LorvexHanlinAgent/LorvexHanlinHost.swift`:
  both read handlers call `listData`; its literal keys are `openCount`,
  `completedCount` and `totalCount`. JSONSerialization preserves that spelling.
- `apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+ListReads.swift`:
  `loadListDetail` supplies `listCounts`, independently of the returned page.
- `apps/apple/core/Sources/LorvexStore/ListRepo.swift`:
  `getListsWithCountsPage` uses the equivalent correlated count queries.
- `apps/apple/core/Sources/LorvexDomain/NamingStatus.swift`:
  the actionable status SQL list is `open`, `in_progress`.
- `SwiftLorvexListTagDeserializers.swift` and `ListModels.swift` preserve the
  original counts in the app model.

The app also has an internal `cancelledCount`. The host's existing public
`listData` does not publish that field, so this change does not add it.

## Implementation boundary

One private, invocation-local function groups the supplied current task rows
by list ID and returns new list objects with the three derived counters.
All other list metadata is spread unchanged. The reserved count keys are
overridden in the response only; no metadata or task row is persisted.

For `list_lists`, the original list catalog is read first. A nonempty catalog
adds one account-scoped raw task collection read and one pass through those
rows. It does not hydrate tasks, scan relationships or query once per list.
An empty catalog keeps the original empty response without reading tasks.

For `get_list_detail`, the original lookup and missing-list error occur first.
The same existing hydrated all-task collection is then reused for the counters
and the actionable page. There is no second task collection read or additional
relationship hydration. The accepted priority/due/ID comparator and pagination
function remain unchanged.

Catalog order, current archive visibility, list lookup, virtual/customized
Inbox, tombstone refusal and every non-counter field remain in their original
paths. The stored-list helper used by `create_list` is untouched; virtual
metadata and derived counters cannot affect list positions or write receipts.
Other tools, auth, schemas, task mutations, canonical dispatch, the store and
native sources are unchanged. Three exact product replacements reverse to
the base source; the evidence packet verifies that equality.

## Current cloud projection and compatibility limits

The existing cloud read path exposes parsed future/opaque sync objects.
This patch counts that existing projection; it neither introduces a decoder nor
claims that the native client has materialized or validated every such object.

In particular, it retains the existing cloud archive predicate
(`!task.archived_at`). The original SQL reference agrees for the represented
valid nullable timestamps in the fixtures. This is not a new validation policy
for arbitrary malformed or future field types. The ordinary future-record
fixture keeps valid current list/status/archive fields, plus unknown metadata,
and confirms that the response counters are computed while stored future
payloads, unknown fields, schema versions and rich bytes remain unchanged.

The native active list catalog additionally filters archived lists and orders
by position/creation/ID. The cloud's existing catalog archive visibility and
ordering are deliberately preserved in this scoped counter change; full
catalog parity remains separate. No blocked-task metadata, Today summary or
daily-briefing behavior changes here.

The map exists only during one invocation. There is no persistent cache and no
new cross-process transaction or cross-request snapshot-isolation guarantee.
List catalog reads now require one task-collection read and linear traversal;
the tests establish a constant collection-read bound, not a large-account
latency or memory SLA.

## Actual local HTTP verification

The new test file calls the existing authenticated HTTP MCP endpoint with
synthetic accounts and the real CloudStore/SQLite implementation. It imports
an independent test-only SQLite reference copied from the original count SQL.
The original read-order SQL helper is an unchanged prefix, and it imports no
product counter function.

The clean RED and GREEN use the same final new fixture and count SQL:

- Fixture: `2b377d9849f4dc016dbb0c7fe0223c6c47e5546a1eb5bcf9496258b480df1445`.
- SQL helper: `6764ce98a7f27327c8755adc15029d3a5e2f050380caba1a49d14dff211e6525`.
- Candidate product: `b145b4c6de4199b27ce1682374ebcc5cdbddae060fbcef6bbda893917cf33838`.

| Phase | Observed result | Qualification |
| --- | --- | --- |
| Initial original run | 7 failed / 2 passed | One real zero-counter failure; six task fixtures omitted required `defer_count` and stopped before their target assertions |
| Corrected original RED2 | 7 failed / 2 passed | All seven failures reached missing or stale response-counter assertions; two original error/write controls passed |
| Candidate GREEN | 30 passed / 0 failed | Nine unchanged new cases plus Inbox 8, list detail 6 and hydration 7 affected cases; no skipped or cancelled tests |

The fixture correction added only the original required `defer_count:0` to
synthetic task seeding. The original source, raw failed run, contract authority
and exact one-span correction are retained. No assertion or product behavior
was changed to hide that setup failure.

The existing three fixture files change only their expected list metadata,
using the independent original count SQL. Their task fixtures, relationships,
rich-state assertions, read/write/error assertions and all other tool oracles
remain unchanged after mechanically reversing those expected-value edits.

The successful cases cover:

- Fresh virtual Inbox with zero counts and no seeded row.
- Open/in-progress/completed/cancelled/Someday, deferred work, task archive,
  tombstones, other lists and same-ID foreign accounts.
- Full-list counts across partial and empty actionable pages.
- Stored customized and future metadata, response-only reserved counters,
  authored notes, rich component state and existing archived-list visibility.
- Twenty-five stored lists with at most one task collection and one list
  collection read per catalog invocation; no relationship hydration.
- Existing detail collection bounds, later status/archive/move/deletion
  changes, and no stale count cache.
- Missing/foreign lists, Inbox tombstones, schema errors and propagated list
  read errors.
- Unchanged `create_list` positions, original write response, exact replay,
  receipt/audit counts and HLC behavior.

Read assertions compare all ten SQLite tables, sequences, total_changes,
in-memory HLC state, receipts and audit before and after HTTP browsing.
The final GREEN completed at 2026-12-04T16:39:47 UTC. The owned Node process was
reaped without cleanup signals. This is actual local HTTP/SQLite evidence;
it does not claim a Swift run, physical acceptance, production deployment or
TestFlight availability.

## Reproducible evidence and handoff

Evidence directory:

`/mnt/development/projects/evidence/lorvex-list-counts-ffe07f-20261204`

Key receipts:

| Artifact | SHA-256 |
| --- | --- |
| `allocation.json` | `7a34a783a7bc332fe34c5cba89f2d10657809758d03bbf0923dd46bbb22a72eb` |
| `allocation-audit.json` | `a93b4d1e31e777fd734d1cd86a26194a1bea56eb198cd01bed4be93f62cb3236` |
| `original-source-proposal.json` | `2e83bbd7d4484ad16abdeedb71f4c1b7715687e2b7fab39fa13a8dc26d570cb1` |
| `fixture-correction.json` | `ce727a0925b4213147cbe5879d8ebe87e04c037df8b1fa5f1de43a7ea80edcd2` |
| `original-red2-classification.json` | `fab118c1341470bc6a74933cf5928e0b22faafe64813acccd15a7b92a1074991` |
| `original-red2/result.json` | `6c429e8e07114764ee1f7e38492c64c79ad27ebe433ad8d03162fca897413929` |
| `original-red2/test.tap` | `10e60620e0a9b75aa7056f98f280ec53fed76dd58ced5bae6ab0d41aa9673f3b` |
| `product-edit-proof.json` | `cda47c921d7c2c4ebd2cb6712a2e042b3c3b23af0936006a4844d91ab88a6e2e` |
| `candidate-green/result.json` | `831300d4d468d10e8e2941e48b6ff121164fc8680bb84dd20e637a7200828abf` |
| `candidate-green/test.tap` | `8566dd4eeb4f7cac6665906b9764e1382f50679ee756495d378495f2b163db02` |

Each runtime phase preserves its actual command, Node version, source snapshot,
exit status, TAP log and owned-process lifecycle. Standard staged source gates
and the final clean commit are recorded separately in the sealed packet.
The previous 903 five-case ordering gate, native/helper builds and long soaks
were not replayed.
