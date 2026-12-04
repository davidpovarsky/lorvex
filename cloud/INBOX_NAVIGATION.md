# Canonical Inbox in cloud list navigation

The cloud can create a task in the built-in Inbox before a native client has
uploaded a list row. Previously, list_lists returned an empty catalog for a
fresh account, while get_list_detail with id "inbox" returned list_not_found,
even though default and explicitly assigned Inbox tasks existed.

The existing list-read handlers now expose the original Inbox baseline when
the account has **no stored row** for that list. This is a read projection.
It does not seed a database row, emit a change, create a receipt, record an
audit entry, or advance HLC state.

## Original authority and precedence

The values come from schema/schema.sql and LorvexStore.ensureInboxListRow:
ID "inbox", name "Inbox", icon 📥, zero sentinel HLC and epoch timestamps.
Other optional columns use the original null defaults; position is zero.

A stored Inbox upsert always wins, including its name, description, appearance,
position, version and opaque future metadata. It is returned only once.
The virtual baseline is appended after the existing stored-list sequence, so
all existing list positions and their relative order are preserved.

A raw row is checked with the account ID, entity type and exact Inbox ID.
An explicit tombstone is **not** treated as a missing baseline. The catalog
continues to omit that tombstone, and detail keeps list_not_found.

That distinction follows the original native design:

- Native list workflows refuse Inbox deletion and archiving.
- The original schema permits deleting Inbox only when no tasks remain, for
  example during a full reset.
- The original list-delete commentary warns that re-seeding a low-version
  Inbox beneath a newer tombstone causes different state on peers.
- This read repair neither resurrects a deleted row nor rewrites its version.

Errors from the original reads propagate normally. A stored future-schema row
retains the existing cloud read behavior; this patch does not claim to validate,
migrate or reinterpret a future schema.

Only the existing list_lists and get_list_detail projection changes.
Task filtering, page limits and offsets, rich-content projection, custom-list
errors, task creation, sync storage and native code are unchanged.
The original stored-list helper remains unchanged for create_list; a separate
read-catalog helper supplies the virtual Inbox. There is no persistent read cache.

## Actual local HTTP evidence

All requests used the existing /cloud/mcp handler, ordinary synthetic accounts,
and the original in-memory SQLite CloudStore under Node.js 24.22.0.
No personal account, production endpoint or native helper was used.

The final test file was unchanged between the original-source RED3 and corrected
GREEN3 executions:

| Phase | Result | Raw log SHA-256 |
| --- | --- | --- |
| Original source, final tests | 3 failures / 5 passes; exit 1 | 1d58a1b4c8d9d3d33fd533f1d854859735448046342af00ae124cbf8d69a89b1 |
| Corrected source, same tests | 8 passes / 0 failures / 0 skips; exit 0 | d86e4fe56c651fcb0d1e654c82f95e1a5639072405c79bf7dd1c7938daf6d0e7 |
| Original affected contract and rich-read tests | 15 passes / 0 failures / 0 skips; exit 0 | 26d12ca728d89f19f2663078a38088f37b8012128121f5e7d8470c3a5986be53 |

The eight focused cases cover:

1. Fresh-account catalog and empty Inbox detail, with no persisted Inbox row.
2. Default and explicit Inbox task assignment, archived-task filtering,
   pagination continuation and bounds, custom-list exclusion, exact rich state
   and ordinary Hebrew/Arabic/emoji text.
3. A subsequently stored customized Inbox replacing the projected seed without
   duplicate rows or stale caching, with exact stored-list order preserved.
4. Account isolation, foreign Inbox metadata/tasks, and unchanged unknown-list
   errors.
5. Explicit Inbox tombstones remaining authoritative.
6. Existing future-schema Inbox metadata remaining exact.
7. Original read exceptions remaining errors instead of becoming default data.
8. Original create_list positions, exact HLC progression, one change/audit/receipt
   per successful write, and identical request replay after navigation reads.

Every read checks all actual CloudStore tables, SQLite sequence values,
total_changes(), and the in-memory HLC values before and after. This proves
the navigation path did not write during the tested reads.

## Ordering correction retained

The first candidate prepended the virtual Inbox. Its seven focused tests passed,
but the unchanged original contracts test caught that the first stored custom
list had moved. That failure is preserved.

The final projection appends the baseline and preserves the complete stored
prefix. Only the new test's placement expectation was corrected. Both original
contract test files remain unchanged. Original-source executions preserve each
test version; final RED3 was recorded before the corrected final candidate.

Independent review then found that the shared catalog helper also supplied
create_list position. An added ordinary HTTP regression reproduced position 1
instead of the original 0. The final code retains the original stored-list helper
for writes and calls the virtual catalog only from list_lists. The candidate
7-pass/1-failure counterexample and both original test versions are preserved.
The final eight-case test is unchanged between original RED3 and GREEN3.

The first affected-contract attempt also encountered a separate child-Git
safe.directory setup failure. It is not counted as a product defect. The final
gate used process-scoped trust for this exact isolated worktree; global Git
configuration was not changed.

Source-bound start/result receipts, original logs, first-candidate sources,
the ordering correction and source authority hashes are retained in:

/mnt/development/projects/evidence/lorvex-inbox-navigation-ffe07f-20261204

## Limits

This is cloud list-navigation acceptance on synthetic local data. It does not
claim personal ChatGPT connection, physical-device acceptance, TestFlight
delivery, a production deployment, or repair of an existing explicit Inbox
tombstone. Those remain separate decisions and gates.
