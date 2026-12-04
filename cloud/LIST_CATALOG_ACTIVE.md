# Active list catalog through the existing cloud MCP

Date: 4 December 2026 (UTC).
Base: a8deb71082ff8223dd3e335982e3804181dc8ca7.
Branch: fix/lorvex-active-list-catalog-20261204.

## Problem and behavior

The original Hanlin host routes list_lists to CoreService.loadLists. That method
uses ListRepo.getAllListsWithCounts, whose default archive scope is active and
whose SQL requires archived_at IS NULL. The cloud catalog still returned stored
archived lists. It could also return an archived stored Inbox where the original
active catalog should be empty.

The list_lists response now filters the already assembled catalog by the existing
cloud archive predicate before deriving counters. This is one product line.
A stored archived Inbox remains authoritative and is omitted; it does not become
an absent row and does not cause a new virtual Inbox to appear. An explicit Inbox
tombstone remains authoritative as before.

Direct get_list_detail remains available for an archived list, as in the original
CoreService lookup. Its metadata, actionable page, counters and errors are
unchanged. The stored-list collection used for create_list is unchanged, so
archived rows still participate in its original position calculation and exact
request replay. No database row, HLC state, receipt, audit or sequence is changed
by a catalog read.

## Source authority and scope

- LorvexHanlinHost.swift lines 349–351 calls core.loadLists for list_lists.
- SwiftLorvexCoreService+ListReads.swift lines 10–22 separates the active catalog
  from loadArchivedLists; lines 26–65 preserve direct detail lookup.
- ListRepo.swift lines 482–527 makes the default counts page active.
- The existing cloud read convention uses the truthiness of archived_at. Valid
  null/missing archive values remain active; valid nonempty archived timestamps
  are omitted. This change does not introduce a decoder or claim native
  materialization of arbitrary malformed or future records.

All non-archive metadata and the current catalog order are preserved. Native
position/creation/ID ordering remains a separate open gap. This change does not
claim complete list catalog parity, new native acceptance, a performance SLA or
production deployment.

The existing future-record test uses a valid archive timestamp and unknown
metadata. Its single affected catalog-membership expectation now requires
absence from the active catalog; its direct-detail, derived-count, rich-content
and persisted-byte assertions are retained. No other existing assertion changes.

## Actual verification

The new test file uses the existing authenticated local HTTP server and real
CloudStore/SQLite implementation with synthetic accounts. Every read compares
all ten tables, sequences, total_changes and in-memory HLC state before and
after the request.

On unchanged tools b145b4c6, seven new cases produced five visibility assertion
failures and two passing original write/error controls. There were no fixture
setup errors, skipped tests, cleanup signals or product changes during RED.
These are five manifestations of the same missing catalog archive filter.

After the one-line filter and one affected expected-membership update, all
24 selected cases passed: seven new cases, nine list-counter cases and eight
Inbox cases. The new fixture is byte-identical between RED and GREEN. The
existing direct detail, account isolation, opaque metadata, counters, read
budgets, create-list positions, exact replay and error propagation checks pass.

The dispatch receipt mistakenly summed these unchanged selections as 23;
the actual selection is 7 + 9 + 8 = 24. The original dispatch is retained and an
explicit bookkeeping correction records the identities. No extra test was
added during execution and no result was relabeled.

| Evidence | SHA-256 |
| --- | --- |
| New fixture | 92bf9bccfc62ec5ebef290bb8be0738c457aeb90cb19543bf5257f9000c9fd64 |
| Original RED result | acc3fe5892f3b5771d40990c3a48dcd219dec8240e2c722ea1e3fd6f3399ec63 |
| Original RED raw log | b89360601cb93094ec741244b3ba80e1d4a00c54eb504888d6be3a5b84872bb7 |
| Candidate result | 21517bd63363ce0e52e5df472e87b7f8b0c96f01816c138e6327066aaaa5c5b0 |
| Candidate raw log | 9d9635b8a78bfca997b936cc098e0a52bd32caa5b9c2e45fd6f7b933f01f8249 |
| Product/oracle inverse proof | b42d665b2e2589768362278046da10496df906fa0169d2b475324329d4c7e090 |

The GREEN ended at 17:10:35 UTC. The exact Node sources remained unchanged;
the owned Node process was reaped with exit zero and no cleanup signal.
The final evidence receipt also checks all recorded supervisor/process sessions.

Evidence is preserved in:
/mnt/development/projects/evidence/lorvex-active-list-catalog-ffe07f-20261204

No native helper, Apple build, long soak, benchmark, personal account or
production service was used. The separate projected-habit HTTP integration
uses its own frozen source and is not counted as part of this gate.
