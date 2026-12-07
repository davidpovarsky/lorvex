# Habit catalog manual-position order

> Historical acceptance record for the distinct-position change. The later
> original-store reader for supported ties is documented in
> [HABIT_TIED_ORDER_READ.md](HABIT_TIED_ORDER_READ.md). The observations, limits
> and retained failures below describe this earlier source; they do not claim
> that tied positions remain unimplemented in the current reader.

## Scope and behavior

The ordinary cloud list_habits reader now respects the original primary manual-position order for a conservative, fully represented subset of the retained catalog. The change is local to that read response. It adds no database query, persistent cache, native process or writer path.

The original Hanlin and native MCP readers reach SwiftLorvexCoreService.loadHabitsSnapshot. Its active-catalog SQL is:

~~~sql
SELECT ...
FROM habits WHERE archived = ?
ORDER BY position ASC, name COLLATE NOCASE ASC, id ASC
~~~

The active argument is 0. Original CloudStore.list returns changed DESC order instead. The recorded HTTP baseline demonstrates a different order even when all five explicit positions are supported and distinct.

After existing active-membership filtering, the new reader sorts a copy by numeric position only when every retained row matches the existing account/entity/ID/version-bound supported metadata and has a distinct safe-integer position. The metadata fence already requires schema 1 through 5 and exact JSON parse/stringify round-trip bytes. There is no position default, coercion, clamping, raw decoder or name comparison.

If any retained row fails a condition, the entire retained catalog keeps its previous order. In particular:

| Input condition | Ordering |
| --- | --- |
| All retained rows have supported current versions and distinct explicit safe-integer positions | Original ascending primary position |
| Any missing, null, non-number or unsafe position | Whole previous catalog order |
| Any duplicate position | Whole previous catalog order; native name/ID tiebreak remains outside scope |
| Any future/opaque/noncanonical row or metadata version mismatch | Whole previous catalog order |
| Empty or one-row catalog | No observable order change |

Known archived rows are removed by the previously accepted active-membership predicate before this ordering decision. This change does not alter that predicate or reinterpret opaque archive flags.

The shared raw habits() helper, complete/uncomplete writers and their exact catalog receipt responses are unchanged. Date selection, existing progress comparison and compatibility fallback, response fields, authored text, related task rich state and all other tool callers remain unchanged.

## Original authority and limits

The independently bound original sources are recorded in source-authority.json, including:

- apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+HabitRows.swift, SHA 6151069e450793b004228fd1d7c852920713302386f79ecfcf2d5072080f867e.
- SwiftLorvexCoreService+HabitReads.swift, plus LorvexHanlinHost and native MCP HabitReadToolHandlers/CoreBridgeClientHabit.
- apps/apple/core/Sources/LorvexSync/ApplyHabit.swift, SHA c871fc212671bdb3a049a2866b0dc9492481c299d49e9dafe2c1ed5ff140fa94.
- apps/apple/core/Sources/LorvexDomain/HabitValidation.swift, SHA fed7d70fa2bee16c1902f33179cdaf4e30e1bb1bfb74625d43e36309bee83afd.

ApplyHabit accepts an explicit Int64 position. An absent/null position can preserve earlier local state, so this reader does not fabricate historical positions. Positions outside JavaScript's safe integer subset retain compatibility order.

Original native name normalization uses the existing sanitizer. Distinct positions decide order before that name/ID tiebreak, so this change does not copy a sanitizer or compare raw names. Native ordering for tied positions remains open.

The fence describes a current cloud projection subset. It is not complete native payload validation, native schema-six materialization, metadata normalization or reconstruction of prior local history. Retained authored fields remain the existing cloud values. The deliberate version-interleaving test proves this specific fallback boundary; it does not establish cross-query snapshot isolation.

The operation performs an invocation-local scan and, only for the supported subset, an array sort. The ordinary 120-row functional case checks the unchanged constant read-query bound. No production, large-account latency, load, native or UI performance claim is made.

## Actual verification

All runtime cases use ordinary synthetic local HTTP and the existing CloudStore/SQLite implementation. No native helper or app suite was run.

| Phase | Actual result | Meaning |
| --- | --- | --- |
| Original frozen new fixture | 7 failed / 1 passed, 8 cases | Seven order equality failures expose one product gap; whole-order opaque fallback passes |
| Unchanged active-catalog first case on candidate | 1 failed | Its old expectation explicitly required raw catalog order |
| Unchanged progress rich-state case on candidate | 1 failed | Its explicit positions 2/1/0 conflicted with its old raw-order expectation |
| Final affected selection | 17 passed; 0 failed/skipped/cancelled | New8 + original active8 + the one affected progress case |

The new eight-case source is byte-identical from original RED to final GREEN. It covers supported schemas 1–5, unrelated metadata edits, archive/unarchive/delete, foreign same-ID rows, conservative whole-order fallback, a real SQLite write between catalog and metadata reads, bounded per-invocation queries, both HTTP wrappers, date/progress behavior and unchanged authored/rich state. Each ordinary read checks all persisted tables, HLC state, receipts/audit and SQLite change counters.

The original native ORDER BY runs in an independent SQLite reference table over controlled explicit rows. Production ordering code is never called by the oracle. The old progress fixture's positions 2, 1 and 0 independently produce IDs in the order ids[2], ids[1], ids[0].

Only two old expectations changed: the active-catalog supported-schema case now uses its existing SQL identity order, and the progress rich-state case uses that explicit independently established order. Their seeds and all non-order assertions remain unchanged; the other seven active cases and twelve progress case bodies are byte-identical. The other twelve progress cases were not rerun.

The initial proposal incorrectly said that all progress fixtures had tied/default positions. SCOPE_ADDENDUM.md preserves and corrects that statement, records the approved fifth path and retains the original proposal. Preparation-only runner/source-generation errors are separately recorded; none is counted as a product failure or test execution. Both original old-oracle failures remain immutable.

## Source and evidence

Base: 3993f83815fbeb610c6ca85fb41251edc3eb9863, tree 9b9437aa72b1b84a4ea8851f37e23d17fe25dee3.

Exactly five repository paths:

- cloud/tools.mjs: ordering within list_habits only.
- cloud/habit-position-order.test.mjs: new frozen ordinary HTTP fixture.
- cloud/habit-active-catalog.test.mjs: one order expectation and its explanatory comment.
- cloud/habit-read-progress.test.mjs: one order expectation.
- cloud/HABIT_POSITION_ORDER.md: this contract and evidence.

Evidence root: /mnt/development/projects/evidence/lorvex-habit-position-order-ffe07f-20261204.

| Evidence | SHA-256 |
| --- | --- |
| Original source authority, 18 files | e4e190bf2345e15f857ff957262a1b1a5c99ff15091272e52d13646e5d96023d |
| Exact product inverse | 5a84d0f1bc3353bef78c0564fa90915fc28423c93063fa703d8b91b06484af76 |
| Original eight-case classification | 00edc570d484d0b215a7a62a185f42f44c99f8b3003df951d80b862f141dec15 |
| Original eight-case raw log | 26b5b25f8f9f67d79d83d958a7b754e069c02a92b530bdc23c86b693642dfa03 |
| Original active-oracle raw log | ea5b324e79775a5b42ab2fbd73b84da610d2558699f9b0107ed430512f491cf2 |
| Original progress-oracle raw log | b0168db3e69e3a3d00c061e338ac8411d629a3e8216f5ff4070e84fca74f3ecc |
| Exact old-oracle inverses | 5c29209d4c9d1425f1ff0998e0f46bf02c3adc8146c53a68b3525ca5eec3f16d |
| Independent progress SQL observation | 2921fc83b58bbfbd95a701d4318190b916144678a0ac896c6029b52da89b88ae |
| Final 17-case result | 079cf98ecd1f12f9948ba682164007b6da294dc70f30248cf708da2cdf798a75 |
| Final 17-case raw log | 0192e00d5131965f04e002a52dd425e382854e7e8910925e0bb8aaf575822727 |

Each runtime phase binds its exact source copy, named case set, original raw output and owned process closure. The final gate binds 74 runtime input files. Standard source gates and independent source peers are retained with the final verification/seal receipts. No native54/29, full/projection HTTP9, helper build, performance, UI or endurance suite was replayed.
