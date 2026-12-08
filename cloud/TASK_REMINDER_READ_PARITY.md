# Active reminder projection: original native proof

Scope: Asana 1221268465522046 (Cloud05). Base: ce354edb427b61662d9f5bac2095d229f513e7e3.

The cloud task hydrators return stored reminder upserts without applying the original task-view lifecycle filter or reminder-time ordering. A cancelled or dismissed reminder therefore remains visible in get_task and bulk task results, and sync arrival order can replace reminder_at order. The sync store must continue retaining those rows.

## Authority and compatibility boundary

The original public Hanlin get_task route loads the task through SwiftLorvexCoreService.loadTask, which calls TaskResponse.loadEnrichedTaskJSON. Its batch counterpart uses the same active reminder projection. TaskResponse.sortedReminders retains only rows whose cancelled_at and dismissed_at are missing/null, then compares reminder_at strings in ascending order.

That filter/comparator and the payload loader are unchanged from boyugou upstream 428223e1edab964008d59d2f2a3e1af7716b46d4. The current TaskResponse file differs from upstream only by the previously retained task rich_content field. The new oracle calls the existing original Bootstrap, EntityApplierRegistry, Apply and TaskResponse code directly.

Released contract 005 admits a required, non-null RFC3339-UTC reminder_at string. All fixtures use valid schema-v5 envelopes with explicit null/string lifecycle fields. This proof does not claim native coverage for invalid/missing/null reminder_at values, or define a new tie-breaker between identical timestamps.

The HTTP comparison uses the three actual original Hanlin reminder fields: id, reminder_at and rich_content. It does not claim equality of the complete native and cloud task response wrappers.

## Frozen real observation

- Input: fixtures/task-active-reminder-inputs-v1.json, SHA-256 0d33bf363abe91fdfd2d396eb964a7f665e8704a64b673383e30732d1aa374b6.
- Native-generated output: fixtures/task-active-reminder-observation-v1.json, SHA-256 f309f3b5df3e2cdb34f509e1a611b3b726d090957e1aad5cad64c3ba1bcc36c6.
- Original observer: native/Tests/LorvexCloudNativeTests/TaskActiveReminderReadObservationTests.swift.
- Original TaskResponse source SHA-256: 0299470a2215687f48552f572eae116f1450586fbda565ba5b577142573357c1.
- Original payload loader SHA-256: 6a0e19ea989b1e8675addd61223e46152268461c83eee6eb0fc00cf47d637478.

Seven fixtures cover an empty task, an explicit-null active reminder, cancelled/dismissed/all-inactive reminders, out-of-order sync arrivals, and mixed lifecycle rows with exact original Hanlin document/component state. The native test asserts single/batch equality, active IDs and order, all stored raw reminder values, no total_changes increment and no outbox writes.

Actual original release-mode Swift execution passed one XCTest covering all seven fixtures. The test source is additional; no original native implementation or helper binary changed. Native job: job_7fba1ec7b3c4, 2026-12-08 05:21:22–05:30:46 UTC. Receipt SHA-256: 058835123620889f752675c0a40edb3c8b40ddfb66cc0fa4a2988c6ae94d8489. Log SHA-256: a1f6c68bb59cfd92cd04e8cfc68f06ecc0cfd48a91c14ff3f26333b642af6f14.

The frozen observation was copied byte-for-byte from that actual native output. It is not a hand-written replacement response.

## Baseline HTTP RED

The unchanged ce354 cloud implementation ran task-active-reminder-read.test.mjs against real authenticated REST/MCP servers and real SQLite stores. The original two controls passed; six cases failed; zero skipped/cancelled. The failures demonstrate cancelled/dismissed visibility, all-inactive visibility, reminder-time ordering, mixed rich reminders, and a later cancellation retained through account-isolated persisted reads.

The REST, MCP and list_tasks results are actually captured before assertions. Reads must preserve every database table, receipt, account clock, audit row and sequence. The persistence case uses the real sync-push route and reopens a disposable SQLite database.

Job job_de9223ba5b85 ended 05:32:33 UTC. Node exited 1. The outer evidence controller exited 0 only because the exact expected baseline failures were captured; this is not a test success claim. Receipt SHA-256: fb45b6478dbb5a58a6e557295149c425f46b31e61efe93c9fa14a7de10e34995. Raw TAP SHA-256: b1ef81e3f1e605cb592d4563eb39736e4ccb55b0149c2fc6c7f6bba012197a4f.

All original raw evidence is retained under /mnt/development/projects/gsd-lorvex-original-ui-20261206/lorvex-task-reminder-read-validation-c301f032/.

## Reproduction

Run the checked-in frozen HTTP regression:

    node --test --test-concurrency=1 cloud/task-active-reminder-read.test.mjs

Run the original native oracle against the frozen observation, using an isolated SwiftPM scratch/cache and the repository's original package:

    swift test --package-path cloud/native -c release -j 2 \
      --scratch-path /your/isolated/scratch --cache-path /your/isolated/cache \
      --disable-testable-imports \
      --filter TaskActiveReminderReadObservationTests/testOriginalActiveReminderProjectionMatchesFrozenHTTPFixtures

Setting LORVEX_TASK_REMINDER_OBSERVATION_OUTPUT writes an additional actual native observation for inspection. An existing frozen fixture is still compared; that environment variable does not replace expected values or permit weakened assertions.

## Unchanged released boundaries

All 358 helper product inputs and its package lock match the existing qualified x86 helper (SHA-256 2be6a464289621d60ca001d7b87cd9cebc1f24fa87f8612befd28aa89839dfdd). The helper's manifest records the earlier product-equivalent source 2cdd786a3d78540a174f24b923ccc3f0a3fd2a9b; it is not mislabeled as a fresh ce354 build.

Released 174 schema.sql, migration SQL 002–008, v5 contract/golden fixture, and checksum entries 001–008 remain exact. The existing checksum-lock additions 009/010 are retained; its entire file is intentionally not labeled byte-equal to release174. No database migration, v5 payload, native helper, account identity or sync writer change is part of this proof.

This document records the original native proof and real baseline RED. Candidate GREEN and affected-contract qualification must be recorded separately before any deployment.
