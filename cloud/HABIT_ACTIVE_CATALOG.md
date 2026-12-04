# Active habit catalog membership

Date: 2026-12-04. Base: `5213e0465544557e73f1a9ef27f94c93ac61cc7b` (tree `fc1f05e6b02378f7ede4931133d0ad0a886365d7`).

## Problem and original authority

The cloud `list_habits` response included archived habits. The original native Hanlin route calls `core.loadHabits(date:)`; the public service calls `loadHabitsSnapshot` with its original `archived: false` default. That query selects `FROM habits WHERE archived = ?` with argument `0`. Native archived browsing is a separate operation.

The exact authority chain is `LorvexHanlinHost.swift`, `SwiftLorvexCoreService+HabitReads.swift` and `SwiftLorvexCoreService+HabitRows.swift`. The native MCP `CoreBridgeClientHabit.swift` and `HabitReadToolHandlers.swift` reach the same public service. Original `ApplyHabit.swift`, `ApplyJsonHelpers.swift`, `PayloadLoaders.swift`, and schema contracts 001–005 establish the Boolean archived representation. The authority manifest preserves all sixteen bound sources.

## Change

Only the `list_habits` response removes a catalog row when both conditions hold:

- The existing account-scoped supported-metadata map matches that captured habit's ID and version. The map already admits only upserts with schema versions 1 through 5 and exact JSON parse/stringify round trips.
- The captured row's `archived` value is exactly Boolean `true`.

This reuses the metadata batch already needed by the progress projection. It adds no query, relationship hydration, persistent cache, value coercion or decoder. Retained rows keep their original order, fields, authored text and completion projection. The shared raw `habits()` helper, complete/uncomplete response catalogs, receipt and replay paths, and all write handlers are unchanged.

The inverse product proof restores the entire original `tools.mjs` byte for byte by reversing this membership span alone.

## Compatibility boundary

Future, opaque, noncanonical, or intervening-version rows retain their previous cloud inclusion behavior. That is a compatibility fallback, not a statement that the native engine accepts or materializes those rows. The filter does not validate arbitrary sync payloads. No native schema-6 capability or historical materialization is inferred.

A real test write changes the stored version after the ordinary catalog read and before metadata inspection. The response keeps that captured row under the original fallback; the next invocation reflects the new row. This is not an account-wide snapshot-isolation guarantee.

Native catalog ordering remains a separate gap. The native query's position/name/ID ordering is used only by the test oracle to obtain the eligible identity set; this patch preserves the existing cloud order.

## Actual verification

The new eight-case ordinary HTTP fixture was frozen before any product edit. It runs the actual cloud HTTP handlers, SQLite store and sync ingress with isolated synthetic accounts. Its membership reference executes the original native SQL against a small independent SQLite table and compares the identity set, without calling the production filter.

| Phase | Actual result | Meaning |
| --- | --- | --- |
| Original new fixture | 7 failed, 1 passed | Seven manifestations of the missing active-membership filter; the version-race compatibility control passed. |
| Unchanged old archived-inclusion case on the candidate | 1 failed | The old fixture explicitly required the previous archived inclusion. Its failure is preserved separately. |
| Final new eight plus existing thirteen | 21 passed, no skipped or cancelled cases | The new fixture stayed byte-identical; only the one old membership expectation/title was corrected from the original SQL authority. |

The old case retains its seeds, completion/deletion controls, and stored archived-state check. The other twelve progress cases are unchanged.

The final gate covers supported schemas 1–5; an all-archived catalog; subsequent archive, unarchive and deletion; same IDs in foreign accounts; future/noncanonical compatibility; a real intervening write; a 120-row catalog with at most one metadata query and a constant read budget; both existing HTTP wrappers; valid authored Hebrew, Arabic, CJK and emoji; rich state; date behavior; and rejected-read state preservation. Read assertions compare all existing application tables, SQLite sequence/change counters and the in-memory HLC. They do not imply performance acceptance for a production-sized account.

All three phase runners bind the exact source bytes and raw TAP, require the exact selected case names and totals, and verify owned-process closure. No native helper, native build, original 54/29/HTTP9 gate, performance benchmark, UI suite or production account was invoked for this change.

## Evidence

Private evidence directory:

`/mnt/development/projects/evidence/lorvex-habit-active-catalog-ffe07f-20261204`

- `allocation.json` and `allocation-audit.json`: immediate scope and ownership.
- `fixture-frozen.json`, `original-red/result.json`, `original-red/test.tap`, `original-red-classification.json`: unchanged original behavior.
- `product-edit-proof.json` and `product.diff`: exact minimal product reversal.
- `old-oracle/result.json`, `old-oracle/test.tap`, `oracle-edit-proof.json`, `oracle.diff`: preserved old expectation and its source-justified correction.
- `green/result.json` and `green/test.tap`: actual final 21-case result and unchanged source bindings.
- `source-gates-result.json`, `verification.json`, and `sealed-receipt.json`: final source checks and immutable handoff.

Original authority packet:

`/mnt/development/projects/evidence/lorvex-habit-active-catalog-proposal-ffe07f-20261204/source-authority.json`

No production activation, legacy-row migration, native materialization parity for opaque rows, or habit-write behavior is claimed.
