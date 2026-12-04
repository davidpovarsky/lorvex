# Planned dates and their existing time range

## Corrected behavior

The existing cloud update_task and plan_task tools could retain a planned time range after removing its day or moving the task to another day. An ordinary local HTTP request reproduced both cases against the unchanged source. The original native core rejected the resulting no-day task with the retained time pair.

The original TaskRepo.Write contract binds the time range to the planned day. The existing cloud patch now follows that contract:

| Requested change | Existing minute fields |
| --- | --- |
| Clear the planned date | Both become null |
| Set a different planned date | Both become null |
| Set the same planned date | Both are preserved |
| Omit the planned date | Both are preserved |

The six added product lines run after the existing tool branches have built their date patch and before the existing writeTask call. The change adds no endpoint, native command, schema or validator. Existing clear_planned precedence, argument validation and error order are retained. The existing transaction, receipt replay and HLC path remain unchanged. Same-day minute preservation matches the native repository, while the cloud keeps its preexisting unchanged-value schedule-register behavior. The native repository marks an explicit same-day assignment as a schedule-register change; this patch does not claim broader clock parity or change that separate behavior. The earlier habit-read projection is byte-identical.

## Original authorities

The evidence directory contains original-authority-bindings.json with exact source hashes.

- apps/apple/core/Sources/LorvexStore/TaskRepoWrite.swift, the original planned_date patch handling: clear sets both time columns to null; a set uses CASE WHEN planned_date IS the requested date to preserve the pair only on the same day.
- apps/apple/core/Sources/LorvexWorkflow/TaskUpdatePreparation.swift and TaskUpdateRow.swift: prepare and forward the original date and time patches.
- apps/apple/Sources/LorvexMCPHost/CoreBridgeClientTaskCreateUpdate.swift: the native MCP update path calls the original service with these patches.
- apps/apple/core/Sources/LorvexSync/TaskSyncRow.swift: the applied row requires a day and valid ordered minutes when a time range is present.
- cloud/server.mjs, store.mjs and payload.mjs: the existing public HTTP dispatch, account-scoped state, write transaction and serialized row.

The SQL implementation is the same-day authority. General catalog prose about a date set does not override its explicit same-day preservation.

## Focused verification

The isolated base is 7d35ce19934f73449e22e542e300f6bb0cebea48. The original product hash was 842ca566de2d9388427ed838b4d285abbc6e8c5ee6da6a8eeddc79a64e84f62c; the candidate hash is 5b01c8dd1eb5d4ca4cc6f60f91622de75ff5fcf6c879accdaa5d0031bf5e1872. The exact same test source, 198ce524fac6ca0d579d3e0ff3af8b7d82bcec44adeabbbf62fc03ad1f062dff, was used before and after the product edit.

The original run executed ten test functions: three passed and seven failed, with zero skips. Six failures demonstrated retained minute fields; the seventh demonstrated original native rejection of the actual HTTP-cleared payload. Same-day, omitted-date and already-untimed controls passed on the original source. The candidate passed all ten functions with zero skips. No fixture, timing limit or semantic assertion was changed between these runs.

The actual local HTTP tests exercise clearing, different-day changes through both tools, same-day preservation, unrelated edits, clear precedence over a supplied date, untimed rows, invalid-date rejection, corrected request-ID reuse, missing and foreign task IDs, and replay after a later scheduling write. They verify exact unrelated task fields and rich/component bytes, due-date preservation, foreign-account rows, the original schedule clock, one change/receipt/audit and one HLC advance per successful write, and unchanged database/HLC state on rejection and replay. The fixtures use the existing CloudStore and local SQLite; no result or persistence layer is mocked.

A separate small differential uses the immutable original native helper 348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8 with the unchanged 15000 ms deadline. On the original source it accepted the valid timed snapshot, rejected the actual cleared snapshot, and accepted a clone repaired only by nulling the two minute fields. On the candidate it accepted the valid timed snapshot and actual cleared snapshot. The candidate repair control was byte-identical to the actual input, so that duplicate native invocation was skipped explicitly, not counted as an additional pass.

This helper differential verifies ingestion and acceptance of the resulting task payload. The helper does not expose native update_task; it was not used to claim execution of that native workflow. The original source establishes the date-move semantics. No helper rebuild, performance benchmark, live account action or full native/UI suite was run.

All 334 native files bound by the immutable helper manifest remain byte-identical. The product reverse-patch proof shows every tools.mjs byte outside the six-line normalization is unchanged, including the accepted habit-read span. The accepted habit tests therefore were not replayed for this isolated change.

## Evidence and limits

The retained evidence directory is /mnt/development/projects/evidence/lorvex-planned-time-contract-ffe07f-20261204. It contains the initial HTTP/native observation and SQLite snapshots; exact red/green commands, source bindings and raw logs; native input/output/stderr files; product-edit-proof.json; native-source-unchanged.json; source-gates.json; and the final verification and commit receipts.

Original RED log SHA256: 2ad6fe1a515293aaf23d17b39f473fd45362c553254b9491cd811c133701e993.

Candidate GREEN log SHA256: d8a33411fe7e4c48a88b6f7441f4589c3067aff7b61d913fa869fea8356229e1.

This change prevents these new tool writes from retaining a time range on a cleared or changed day. It does not migrate existing invalid rows, add cloud time-editing fields, alter explicit native time patches, establish broader sync acceptance, or imply deployment, physical-device acceptance or a TestFlight release.
