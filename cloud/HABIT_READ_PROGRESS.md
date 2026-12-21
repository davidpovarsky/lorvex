# Habit progress in the existing cloud read tool

## Behavior corrected

The original cloud list_habits implementation marked a habit completed whenever a matching habit_completion row existed. A row with value 1 for a daily target of 3 therefore appeared completed. An ordinary local HTTP request against the unchanged source reproduced that exact result.

The original Swift service defines completion as value >= target_count. This change applies that comparison to represented current progress in the existing list_habits response. It changes no write tool, schema, renderer, native model, server route or response field.

## Deliberately limited comparison

The original account-scoped completion and habit catalog reads still run in the same order. Their returned order, date matching, authored fields and exceptions are preserved.

One additional account-scoped metadata query loads the relevant upsert rows for schema versions 1 through the existing SCHEMA_VERSION 5. A row enters the comparison set only when its raw payload equals JSON.stringify(JSON.parse(payload)). The set binds entity kind, entity ID and exact version. Decimal or exponential integer spellings, extra whitespace, duplicate keys and other encodings that do not round-trip exactly retain the old behavior. A concurrently replaced version cannot supply eligibility for an earlier parsed row.

A matched completion is compared only when both habit and completion are in that set and all these conditions hold:

- target_count is a positive safe integer.
- value is a positive safe integer no greater than 1000, the original ApplyEdge completion limit.
- completed_date is the selected day.
- The completion's entity ID is exactly habit ID, a colon, and that day.

The target itself has no added 1000 ceiling: the inspected original HabitValidation normalizes targets to at least one, whereas ApplyEdge bounds the completion value. No count is coerced, defaulted, clamped or summed. A previous value in the change history and a completion on another date do not add to the current row.

For future, opaque or otherwise unsupported progress, a matched row retains the original presence-based completed result. That compatibility result can still be true for data the native app would not accept. It is explicitly outside this fix's truthful current-progress guarantee. The raw round-trip and small numeric/identity guards are not a full native payload validator, migration or schema-6 materializer.

All raw payloads, schema/version metadata, unrelated rich content and interactive state remain unchanged by browsing. The local comparison map is discarded after the invocation. The existing multi-query read does not gain transaction snapshot isolation.

## Original authorities

The source bindings are preserved in original-http-observation-result.json in the evidence directory.

- apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+HabitCompletion.swift: completion is value >= target_count; original write behavior is separate.
- apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService+HabitRows.swift: a read selects the current habit/date value, with zero for absence.
- apps/apple/core/Sources/LorvexSync/ApplyHabit.swift and LorvexDomain/HabitValidation.swift: original typed target handling.
- apps/apple/core/Sources/LorvexSync/ApplyEdge.swift and LorvexDomain/ValidationLimits.swift: completion values are positive Int64 values at most 1000.
- apps/apple/core/Sources/LorvexSync/SyncPayloadContractRegistry.swift: composite identity binds habit_id and completed_date.
- schema/sync_payload/005.json: original current habit and completion wire fields.
- apps/apple/Sources/LorvexHanlinAgent/LorvexHanlinHost.swift: the native host exposes targetCount and completionsToday.
- cloud/store.mjs: existing cloud ingress, parsed catalog projection and account isolation.

These authorities were read and hashed. No native helper or native test job was run for this cloud read change.

## Actual verification

The isolated base is fc10b18240c8c4ef87c59f14f7f7aa9912525b44. At allocation the root integration was c7ac31c5697840a5a1d06ee6ce7bb9981257b622; its cloud/tools.mjs was byte-identical to the assigned base.

Evidence directory:

/mnt/development/projects/evidence/lorvex-habit-read-progress-ffe07f-20261204

All test requests use the original server over loopback HTTP, synthetic accounts and the actual SQLite store. The test setup uses the original public sync ingress. It does not replace the read result or native engine.

The focused cases cover partial, equal and above-target counts, absence and tombstones, the current composite row, explicit and account-local dates, account isolation, catalog order and authored text, preserved rich state, future and unsupported progress, raw lexical compatibility, existing decoding errors, and a bounded metadata/read query count.

Every successful read compares all ten tables, SQLite sequence, total_changes and the in-memory HLC before and after. The corrupt-row error control independently checks that its failed read preserves state as well.

| Phase | Exact test source SHA256 | Actual result | Raw log SHA256 |
| --- | --- | --- | --- |
| Original source | 8ffbb3d1cb75d9510e1f3d8359b08b5b5f70daaf897c3a1f20af4c78b7a9494d | 6 passed, 7 failed | 19c16131867186596447bfd4017a740bf16130c0c6f27f4007bddf360514a166 |
| First candidate | 8ffbb3d1cb75d9510e1f3d8359b08b5b5f70daaf897c3a1f20af4c78b7a9494d | 13 passed, 0 failed | 0c5f2eccf0216db04a7ffb16202f1c6a4de9edb25fb674a264f037fcf0252267 |
| Final candidate | 6e5b18632e2b905865fa2c4fc184065d65dc620ed886aa5570e50d9d0ed2a293 | 13 passed, 0 failed | 152400715e0d5e5ce3c2aa24d7158cdf30dfdc89287f7c6d62e0063e55218e4d |

Six original failures are incorrect partial-progress outputs. The seventh came from an unnecessarily exact metadata-query assertion: the original implementation performs zero such queries, which is not itself a regression. Root review corrected only that instrumentation oracle to at most one query, conditional account-scope checks and a constant total-read budget. All semantic and no-mutation assertions stayed unchanged. The original test/log and the exact test diff are retained; the first candidate pass is not relabeled as a run of the final test source.

The final run observed one metadata query on each of two 120-habit HTTP reads. Each read used 26 recorded queries including 22 queries from the test's before/after state snapshots, leaving four actual HTTP read queries. This is a query-count proof, not a latency or large-account SLA measurement.

Final product SHA256: 842ca566de2d9388427ed838b4d285abbc6e8c5ee6da6a8eeddc79a64e84f62c.

The test command is node --test --test-concurrency=1 cloud/habit-read-progress.test.mjs on the original available Node v24.22.0 runtime. Phase start/result receipts bind exact commands, source hashes and raw logs. The files use the historical .tap suffix but contain Node's original default reporter output without conversion.

## Separate open writer gap

The same baseline probe also exercised the existing complete_habit writer on synthetic data. With current value 2 and target 3, it wrote value 1, cleared the note, replaced created_at and left an existing skip row. The inspected original Swift service increments to the target, preserves note and creation time on update, and removes the skip. Its activeHabitRow boundary also rejects archived habits.

That writer was not changed or claimed fixed here. The observation and original authorities are preserved for a separate integration through the existing native engine. No parallel habit engine was added to JavaScript.

## Scope of delivery

This is a cloud source fix with focused local HTTP evidence. Native UI acceptance, production deployment, live account validation and TestFlight remain separate project gates. Existing stored data is not migrated, and opaque compatibility behavior remains explicitly outside full native parity.
