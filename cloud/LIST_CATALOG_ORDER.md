# List catalog order — 4 December 2026

## Product change

The existing authenticated list_lists tool now follows the original list
catalog order when all retained rows have unambiguous comparison keys:
position ASC, created_at ASC, id ASC. A description-only edit no longer moves
a supported list to the top simply because its cloud row changed most recently.

This is a response projection. It does not persist a position, seed an Inbox,
rewrite payloads, or change the existing active-list membership and counters.
The stored-list helper used by create_list is unchanged. Direct list detail,
task ordering, Today, search, authentication, receipts, schemas, native source
and the canonical command bridge are outside the product edit.

## Original authority

The original call path is HanlinHost.loadLists → the original core service
loadLists → ListRepo.getAllListsWithCounts → ListRepo.getListsWithCountsPage.
The latter executes the active-list SQL ordered by
l.position ASC, l.created_at ASC, l.id ASC.

The original database column is a nonnegative INTEGER and the original Swift
row reads an Int64. Creation text and IDs are compared in SQLite's original
text order before model date parsing. The native schema seeds Inbox with
position 0 and the epoch creation date. A persisted Inbox's own metadata takes
precedence; it is not forcibly pinned first.

Authorities are bound in the evidence directory's authority.json, including:

| Original source | SHA-256 |
| --- | --- |
| SwiftLorvexCoreService+ListReads.swift | 1ab9dbb3afe11970fef3b69a4fa5c50e58a6e66e6e4912413662e8f56cf0c5f0 |
| ListRepo.swift | 21469b876fd78ad4acf3672ddc6a5f981c4510577e98a55ef17af78a6e51907b |
| ApplyList.swift | f7710281dbfa3c9d2a43041fa70024b851bae2ded41acb199e91e29e02af5291 |
| JSONParse.swift | cb44f686ff964eeb6b8440dd2032bcdfcecd83958463877049b3f5b3bcc6f710 |
| schema.sql | 6f0e04c2cfb11a7496471fe90fac86161ca85633ee2cf99ae670a9c9b247ddeb |

The test-only originalListCatalog executes the original SQL order independently.
It imports no product comparator and does not stand in for compiled Swift
validation. The existing task-read and count SQL references remain unchanged.

## Conservative comparison boundary

A catalog of fewer than two rows needs no ordering query. Otherwise, one
account-scoped list metadata batch binds each returned row to its entity ID and
current envelope version. A retained persisted row is sortable only when:

- Its operation is an upsert and its schema is an integer from 1 through 5.
- Parsing and reserializing its raw JSON produces exactly the same bytes.
- Its payload ID, position and raw creation text match the already-read row.
- Position is an explicit nonnegative JavaScript safe integer.
- Its creation text and ID are nonempty printable ASCII comparison keys.

The ASCII restriction makes the direct lexical comparison identical to the
original SQLite text order for this supported subset. No byte conversion,
Unicode normalization or new decoder is introduced. Authored names,
descriptions and rich task content are not comparison keys and remain unchanged.

An absent stored Inbox is recognized only as the exact original virtual
baseline. A tombstone, persisted row or archived Inbox keeps the existing
behavior. Excluded archived or deleted rows do not prevent ordering the retained
valid catalog.

If any retained row is future, non-lossless, missing a key, outside the safe
integer subset, changed between the two reads, or otherwise ambiguous, the
**entire catalog keeps the original cloud order**. It is not partially sorted.
No missing position is replaced with zero. This matters because original native
Apply can preserve a previously materialized position when an incoming value is
absent; that device history cannot be recovered from one current cloud envelope.

The original collection read still occurs first. Its existing read/JSON errors
propagate as before. A later metadata snapshot that cannot be compared only
selects the compatibility fallback; it does not create a new catalog read error.

## Actual verification

Base: e200fc9c15d308a67d0e0bd0e86610ff06a43110, tree
d53001100dafd5ac32b3f011cf2502c4a11c60ed.

The new ten-case fixture was executed once against the unchanged product before
the edit. Seven ordered-row assertions failed and three compatibility/query
controls passed. There was no fixture failure or assertion correction in that
functional baseline.

A description-only edit changed the original response from [3,2,1,Inbox] to
[1,3,2,Inbox]. The independently executed original SQL expected
[Inbox,2,3,1] both times. With the fix, the exact same fixture observes that
stable expected order.

The final functional gate passed **34/34**, without skips or cancellations:

| Gate | Cases | Result |
| --- | ---: | --- |
| New catalog-order HTTP cases | 10 | PASS |
| Existing Inbox navigation | 8 | PASS |
| Existing list counters | 9 | PASS |
| Unchanged active-catalog cases | 7 | PASS |

The new fixture and its independent SQL bytes stayed unchanged between RED and
GREEN. Only two Inbox order expectations and one counter-catalog order
expectation, plus their imports, were updated to the independent SQL authority.
All their other fixtures and assertions remained intact. A preparation-only
exact-span assertion in the script editing the old counter expectation was
preserved, then corrected before any candidate execution. It was not a product
or test failure and did not alter the new fixture.

The cases cover manual positions, creation/ID ties, persisted and virtual Inbox,
schemas 1–5, the maximum safe integer, future and non-lossless compatibility,
missing/null keys, active membership, tombstones, same-ID foreign accounts,
counters, rich content, direct archived detail, and a real intervening list
write between the collection and metadata reads. The next read refreshes from
the new row; no persistent cache is used.

Read checks preserve all ten database tables, sequence counters, HLC state,
receipts and audit. Query instrumentation permits at most one additional
metadata batch and proves a constant query budget at 2 and 25 stored lists.
An empty active catalog still reads no task collection. This is a query-count
property, not a large-account latency claim.

The gate used local loopback HTTP and synthetic accounts with the original
Node/SQLite service. The native helper environment was removed. All 56 bound
source files stayed unchanged during each phase. The owned Node session closed
without cleanup signals or remaining child processes.

## Evidence and limits

Evidence:
 /mnt/development/projects/evidence/lorvex-list-catalog-order-ffe07f-20261204.

- Allocation: 96076b43dd9e7630c5653adb3de05bffb32dcb9747ffaac4421b560e183c85f9.
- Original result: b40213004deecb3540509a9ed88d62e78a11a3c7384816f3b8069a6900e5ffbf.
- Original raw TAP: 6b8f6ba19044391745d7109caabe05de224ceb3260edec8c5caf272d1e9b640e.
- Final result: ef207cdfe5587740f16315f32909dc797f744e9a3c303df6235c30b91c494c04.
- Final raw TAP: 9d7c665dd140570b8d8214ca03c402a78a52cd77a673d46ccd2084aa32f184ab.
- Product: f513bb3de6666a443adf918ace58e0236e5418cbe9c62ecc492d93ddfe7ade45.
- New fixture: 6a7446e28b58bb19c852cac2ef3573752f5a1fe5f1e81fbaa5df4aa448f8d42e.

This is deliberately narrower than all valid native Int64 positions, all
future schema materialization, or reconstruction of device history. Lossless
JSON and ASCII comparison keys are not a full native payload validation claim.
Opaque rows retain existing cloud compatibility. Reads do not establish a
transactional snapshot across independent collection/metadata calls.

No native build, native54, differential29, habit HTTP9, soak or performance gate
was repeated. There is no production deployment, existing-data migration,
physical-device, Apple acceptance or TestFlight credit from this change.
