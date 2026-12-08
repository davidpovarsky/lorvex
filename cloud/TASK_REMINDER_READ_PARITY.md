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


## Qualified correction and affected contracts

The isolated product commit is 56f4f4bd59080dccc23f3849c16e1988f782fc86, following proof-only commit f4e66d2eaea6c72d165a9fbf740d4758aa037465. Only task-result.mjs changes product behavior: both task hydrators share the original active-reminder view projection. The filter creates a copy before sorting; raw account rows, payload fields, identities, sync clocks and other relationship ordering remain intact.

The same eight HTTP tests, input fixture and actual native output now pass 8/8 with zero skips or cancellations. No assertion or input changed between the baseline RED and candidate GREEN. Job job_b9fa19d1d97c ended 2026-12-08 05:36:07 UTC. GREEN receipt SHA-256: 695d9db9ea1a3c2425900d26fe48e973b6a0adf4f8d77c808833203d24d355a0.

The already compiled original oracle was also executed once with observation-output disabled, so its ordinary frozen-fixture comparison ran. It passed the same one XCTest/seven fixtures. This is not a second distinct native case or a full native-suite claim. Log SHA-256: 0edcad7ca1527d272f542bcf809c06e1ee189506b8b9c793fcc3d1f9c2d6216a.

All 71 existing affected functional contracts passed, zero skipped/cancelled, on the same product source with the genuine source-qualified unchanged helper. These cover account-scoped hydration and scan counts, rich content and component state, original lifecycle/projection paths, durable server behavior, and existing native payload contracts. The nine original test files and assertions were unchanged. No performance threshold or historical failing benchmark was rerun or reclassified.

Affected job job_e590759eef9f ended 2026-12-08 05:40:08 UTC. Receipt SHA-256: b29db214806b75146501700cd3e789144740e4e9bbede517065c109b015149e8. Raw 71-case TAP SHA-256: b4751ae026a44cc05dd6fa9547fdfa521c72724c566886bb2a2d37c8139f9107. The eight new cases and 71 existing cases are disjoint, giving 79 distinct passing HTTP/contract tests on the qualified product; this is not a fresh full repository-suite claim.

Source/helper/fixture hashes were checked before and after both commands; the owned child process groups exited naturally without signals. All358 native product inputs, the existing helper binary/resources and its package lock remained unchanged.

Production deployment remains a separate gate: exact live code/helper/schema checks, a populated online backup, independent restore/readback, immutable encrypted archive verification, and a bounded managed activation/rollback reviewed by the root owner.

## Actual production-architecture qualification (2026-12-08)

The 20-file candidate runtime was qualified on Oracle ARM64 with the existing
installed original helper SHA-256
2f2385f884b9d191d4a3a1a75ae5d3a60e589e7398dc1aa25f0bbb36ca45910b.
All 358 original helper source inputs, the package lock and all 24 native
files match the previously qualified deployment. No native rebuild is claimed.

The eight unchanged REST/MCP reminder cases passed at 06:04 UTC (log
718854ca357a339b51d9f84166ff19809903066fb94a707ffd741ac66d790e4a).
The same invocation then failed in the old live-acceptance fixture after three
checks: it dereferenced a reminder through get_task after canonical completion
had cancelled it. The original failure remains in receipt
aec8ef69799dde4ae99ec359dbc889dc39524ab05e0998968cd782e70de45be3,
log 81012c2274118f7600d9bbadf4565d363a25e457bc36001465a1c96483dbb321.

Original LifecycleReminders.cancelActiveReminders (file SHA-256
0dd741306a426b611cf26b31a562ba50a94fd449a057b08e613c8f203e525315)
cancels active reminders; the retained December 3 fixture is in the past.
Original rewind only revives eligible future reminders. The narrow test-only
successor now explicitly requires the cancelled reminder to be absent from
get_task, while the existing actual HTTP sync/changes history must retain its
upsert, exact ID, cancellation and byte-exact independent rich document.
It retains the original actions, nine check flags and budgets.

Only that affected live gate was rerun, and all nine checks passed at 06:07 UTC
with naturally closed child group 361219 and no signals. The eight prior ARM
cases were not rerun. Combined source-bound qualification receipt:
bfd36991b1d8c6a7c8bc0333b5dc0fe6bc0ff48eb75050d8373be2bd1d11f75f;
actual original live receipt:
2b9bc833eb579713b758c57f2fbe276737e29835aedf570169a72521a1934de7.
The entire live service identity, production rows/schema and installed
runtime/helper were verified unchanged. Deployment is a separate gate.

Oracle evidence:
/mnt/development/projects/lorvex-production-reminder-9e57-c301f032-r1/.
