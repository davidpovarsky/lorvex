# Original daily briefing read

Implementation checkpoint; actual new native acceptance is pending.

The cloud's existing get_today response always contained briefing:null. This additive read uses the original Swift SyncEnvelope validation, public Apply transaction, DailyBriefingRepo and Foundation trim for one captured current account/day envelope. No copied text sanitizer, writer, account snapshot, renderer, plugin or server is introduced.

## Activation and compatibility

The default remains unchanged and synchronous. Enable only a newly qualified paired native artifact by setting LORVEX_DAILY_BRIEFING_READ_CONTRACT=daily_briefing_read_v1 together with LORVEX_CANONICAL_CORE_EXECUTABLE. A missing row requires one indexed account/day lookup and no helper process. A stored tombstone is passed unchanged. This work does not enable production.

The response acknowledgment includes the exact canonical day and one typed outcome. Materialized text is returned exactly after original native normalization and trim. Absent returns null. Only original schema-too-new / operational-HLC deferral and original envelope / invalid-payload refusal select documented null compatibility. Resource, SQLite, parser, subprocess, timeout and response-contract errors surface. An old helper is never used as capability discovery and is not retried.

A fresh one-row materialization cannot reconstruct a device's earlier materialized value behind a future envelope. Schema6 follows the original known-field forward-compatibility path; valid schema7 is deferred. These outcomes do not claim native historical-state parity.

## Original and new boundaries

The existing NativeRequest decoder, NativeExecutor task/habit flows, Bootstrap implementation, transport, core/app engines and schemas are unchanged. The CLI adds one explicitly acknowledged action. The reader may create temporary original tombstones, payload shadows and apply timestamps, but exports no envelope, outbox, repair or HLC. It does not install a device checkpoint, HlcSession or observer.

The Node adapter captures one raw row through the original store.wire before awaiting the existing bounded transport. The original day/task/headline output is already captured. Both production HTTP wrappers already await tool results; get_today remains outside the synchronous write/receipt transaction. No ordinary write function becomes async.

## Verification checkpoint

On exact original41ae, the frozen eight-case ordinary HTTP fixture produced seven failures and one control pass. Six failures are actual stored visible text still returned as null. The seventh is the separately classified new typed-refusal observation: original code never invokes the helper. The absence/default-opt-out control passed. No helper ran in this original gate; all owned processes closed.

Original result: f6e0ce1632bba9610e10d6b55798cab355ee36e2c17f397ab9411f3e5aa0f8dc.
Original raw TAP: 71c7f75cd19dd5f0e5a914d2888fe07b8cd054fa5e054eabb74592c24cd130db.
Frozen HTTP test: 4d5ac0d1c58598028e5f652e04bf4fa78773ef39c1f11fa8801af582e3ff1ea4.

Thirteen new native methods are prepared for the one coordinated HLC + reader build alongside the original54 helper tests. Eight actual HTTP cases await that qualified immutable artifact. Five transport-policy cases passed on the implemented Node boundary: explicit configuration errors, a genuinely unsupported original helper, response-contract violations, missing executable/invalid output and the unchanged fifteen-second timeout. Their eleven recorded process attempts all closed; this includes one failed spawn. They establish transport behavior only, not native read success. Result bfba07930083ef59438dfbeec25d44c34dfe13d9d1f3e49e9a24ae5c281bc7f1; raw TAP 18de092967efc367c363a447b8605d628e54e4da7818c7768378f76e973c1196. Existing 15-second / 32 MiB limits are unchanged. This checkpoint does not claim native GREEN, performance, device, UI, release or production acceptance.

Evidence root: /mnt/development/projects/evidence/lorvex-daily-briefing-native-read-ffe07f-20261204.
Source policy bdfb36d4; absent-row refinement2fd5c685; allocationfd6afcb7.
