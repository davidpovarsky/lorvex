# Lorvex 1.0.0 (Build 174) — Post-Release Completion Evidence (2026-12-06)

- **Asana Project:** `1220770501963372` / **Root Task:** `1221195616814551` (recorded in GitHub for Asana sync; Asana MCP unavailable in this session)
- **Development Heartbeat Run:** `agy-lorvex-173-final-cont-83158997`
- **Repository / Branch:** `davidpovarsky/lorvex` — `integration/lorvex-next-release-a81ecac4` (ready for owner-approved merge to `main`; not merged or force-pushed)
- **Product Source Commits:**
  - Fix commit: `4f57bda38a3a98f46077a829299eea229d976d25`
  - Build bump (`173 -> 174` in 8 files): `21ad0ea448c9fc3d9752a3197afde3c4d26b53b8`
  - Schema-freeze arming (`001..008`): `3d87d0a59c7666ed87c8b47d233fd918e961726e`

## 1. Core, Schema, Index & Benchmark Fixes Verified

1. **Partial Index Migration `008_rich_content_search_index.sql`:**
   - Added `schema/migrations/008_rich_content_search_index.sql` + byte-identical mirror at `apps/apple/Sources/LorvexCore/Resources/Migrations/008_rich_content_search_index.sql`
   - Index: `CREATE INDEX IF NOT EXISTS idx_tasks_rich_content_plain_text ON tasks(json_type(rich_content, '$.plainText')) WHERE rich_content IS NOT NULL AND archived_at IS NULL;`
   - Normalized SQL SHA-256 (`MigrationSqlChecksum.hexDigest`): `54d428e1ddad715754178bc8d665da0e7d5f72e8a906f55e02383a0c8b2bd53d` recorded in both `checksums.lock` files and armed in `schema/migration_policy.json`.
   - **`EXPLAIN QUERY PLAN` Proof (`LORVEX_BENCH=1`):**
     - `search-fts`: `SEARCH tasks USING INDEX idx_tasks_rich_content_plain_text (<expr>=?)` (zero full table scan on `tasks`)
     - `search-trigram (CJK)`: `SEARCH tasks USING INDEX idx_tasks_rich_content_plain_text (<expr>=?)`
   - **Performance (10,000 tasks, `LORVEX_BENCH=1`, 25/25 PASS):**
     - `search-fts @ 10000`: `3.996 ms` (down from `4.636 ms`)
     - `search-trigram @ 10000`: `14.156 ms` (down from `17.848 ms`)
     - `load-today @ 10000`: `2.611 ms`, `dependency-graph @ 10000`: `9.648 ms`, `overview-snapshot @ 10000`: `14.716 ms`, `list-tasks-filtered @ 10000`: `36.066 ms`, `calendar-timeline-range @ 10000`: `54.119 ms`
     - Writes (zero regression): `task-create @ 10000`: `1.558 ms/op`, `task-update @ 10000`: `1.418 ms/op`, `task-complete @ 10000`: `1.483 ms/op`, `sync-apply-1k-batch @ 10000`: `740.510 ms`
2. **All 10 `LorvexAppleCore` Failures + App-Layer Schema & Benchmark Alignment:**
   - `TaskResponseTests` (2): added `rich_content` to 29-column schema and canonical JSON fixture.
   - `SyncFieldRoundTripProbeTests` (2): valid v5 JSON-object sentinel for `rich_content`.
   - `ListFallbackReemitDedupTests` (4): updated hardcoded `payloadSchemaVersion: 1` to `LorvexVersion.payloadSchemaVersion` (5).
   - `TaskRegisterLocalIntentReplayTests` (1): added `rich_content: .null` to content register snapshots + regression assertion that modifying `rich_content` invalidates `.content` intent.
   - `ProviderCalendarOriginTests` (1): pinned exact migration version `6` (`006_provider_calendar_origin`).
   - `SchemaMigrationLoaderTests`: updated expected shipped ladder to `[2, 3, 4, 5, 6, 7, 8]` including `rich_content` and `rich_content_search_index`.
   - `WriteSyncBenchmarks`: updated inbound sync envelope fixtures to full v5 task payload contract.
   - `cloud/read-hydration-benchmark.mjs`: aligned expected task order with `LIST_DETAIL_WORKING_SET.md` (`NULLIF(priority_effective, 4) ASC NULLS LAST, due_date ASC NULLS LAST, id ASC`).

## 2. Verification Summary (0 Failures)

- `LorvexAppleCore` full `swift test`: **PASS (0 failures across all 6 targets: `LorvexWorkflowTests`, `LorvexSyncTests`, `LorvexStoreTests` 665/665, `LorvexRuntimeTests`, `LorvexDomainTests` 794/794, `LorvexBenchmarks` including `ExplainQueryPlanCITests.testHotReadsStayIndexBound`)**
- `LORVEX_BENCH=1` full `LorvexBenchmarks`: **25/25 PASS (0 failures)**
- App-layer focused suites: `SchemaMigrationLoaderTests` **12/12**, `SwiftCoreSchemaResolutionTests` **2/2**, `RichContentServiceTests` **5/5**, `LorvexStressSeedTests` **PASS**, `LorvexHanlinAgentTests` **31/31** (`reopenedOwnerCannotAuthorizePreviousLiveSession` verified solo in 0.171s)
- Schema/migration/contract gates: `verify_migration_ladder.py` PASS (8 entries / 7 migrations), `verify_schema_freeze.py` PASS (armed `001..008`), `verify_schema_embed.sh` PASS, `test_verify_migration_ladder.py` 40/40, `test_verify_schema_freeze.py` 30/30, `test_verify_sync_payload_contract.py` 48/48
- `cloud/read-hydration-benchmark.mjs`: **5,000 tasks RC=0 (`101.20 ms`, `withinDeadline: true`)**, **10,000 tasks RC=0 (`192.93 ms`, `withinDeadline: true`)**
- `cloud/*.test.mjs` pure-JS contracts (OAuth, MCP auth, rate-limit, rich-content, sync-push, hydration): **305/305 PASS** (native Linux helper cases already passed 376/376 on server; no server code changed)

## 3. Build 174 TestFlight Delivery & Encrypted Archive Receipts

- **Version / Build:** `1.0.0 (174)`
- **Signed IPA:** `LorvexMobileApp.ipa` (`98,919,207` bytes, SHA-256 `f20f3b698ed5a1c034eb7fc96e63677a956f7a244f8fa7a76c23ee395be57613`)
- **Integrity Checks:** `archive_ios.sh --export` PASS (Mach-O closure PASS, recursive IPA integrity PASS 5/5 targets `NA6HPWARQ2`, bundled `008_rich_content_search_index.sql` verified in iOS & watchOS `LorvexCore.framework`, 9/9 Hanlin OpenUI assets exact byte match)
- **Apple Validation (`xcrun altool --validate-app`):** `RC=0` (0 errors)
- **App Store Connect Upload (`xcrun altool --upload-app`):** `RC=0`, Delivery UUID / Apple Build ID: `a622e477-a18f-45e8-aa05-56b4b43d34e9`
- **App Store Connect Readback:** `processingState: VALID`, `internalBuildState: IN_BETA_TESTING`, `betaGroup: Lorvex Internal Testing` (`ef4b652c-6ffb-4509-bcd0-350158295f69`, `hasAccessToAllBuilds: true`, `confirmedInGroup: true`)
- **Encrypted IPA Archive:** `dev_archive_crypt:IPA/Lorvex/3d87d0a-174/LorvexMobileApp.ipa` (`VERIFIED_OFFLOAD_OK` + `VERIFIED_RESTORE_OK`)

## 4. Owner-Gated Items Remaining

- **Personal ChatGPT Account Live Sign-In & Model Execution** (`1220820292511448`, `1220828170452113`, `1220773422959000`, `1220772596801628`): intentionally NOT marked complete; requires owner's interactive sign-in & live model response on physical TestFlight device.
- **Branch Merge to `main`:** `integration/lorvex-next-release-a81ecac4` is clean and pushed for owner approval; not merged to `main`.
