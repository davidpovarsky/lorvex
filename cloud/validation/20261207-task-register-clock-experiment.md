# Isolated task-register clock experiment

This candidate is **not qualified for integration**. Its original native build and functional checks pass, but one of the three frozen 10,000-record observations reaches the unchanged 15-second deadline. The failed observation remains part of the result.

The sole product change replaces the private `TaskSyncRow.canonical` call to `Hlc.parseCanonical` with the existing package `Hlc.parseSyncVersion`. The existing fast-path implementation, original canonical fallback, outer apply error mapping, JSON parse session, schema and dependency locks remain unchanged. Exactly one of 354 native product inputs differs.

## Functional evidence

The original `cloud/native/build.py` passes 102 methods at product source `534a6e033e6792f664ddbb8611ea45ca8c1e7f93`. This inventory contains all 101 method identities from source `3757fbd30733339a82dfffdf67ba7e9b7a4150fc`, plus the populated version-eight upgrade and backup/restore case previously added by `05a4ade885ca3fc9e890b25b7a976388f97adf50`.

The test-only follow-up `cd1813efdb8d60f03c79b3d8c41e52c51702c056` retains every original assertion and adds a direct fast-path versus original-canonical comparison to the existing four-method corpus. All four methods pass, covering 46,753 inputs and exact typed results, canonical bytes, error cases and error bytes. These are four strengthened executions of existing methods, not four additional unique methods.

## Frozen timing observations

| Records | Observation 1 | Observation 2 | Observation 3 | Deadline result |
| --- | --- | --- | --- | --- |
| 5,000 | 11.078 s | 7.236 s | 5.453 s | 3 of 3 complete |
| 10,000 | 15-second timeout; 15.370 s wall | 11.819 s | 12.721 s | 2 of 3 complete |

The original observer, exact synthetic fixtures, sample order and 15,000 ms helper deadline are unchanged. Only descriptive controller metadata distinguishes this experiment from the accepted runtime. Every completed raw output is byte-identical to the accepted current output for its fixture. The timeout closes its original child with SIGKILL and produces no output. All six children are confirmed closed. The 12-second margin is not met for all 10,000-record samples.

CPU pressure changed materially during the run. This is retained as a confounder and does not establish a causal speedup, excuse the failure or justify selecting only favorable observations. No samples were dropped or repeated. The earlier failure on the accepted x86 helper also remains preserved.

The accepted production runtime and ARM helper are unchanged. Current and released-client HTTP gates have not been rerun with this failed candidate helper; any future adoption requires those affected boundaries to be qualified against the new helper.

Exact source, helper, observer, fixture, test-log and result hashes are recorded in [the machine-readable receipt](20261207-task-register-clock-experiment.json). Raw logs, inputs, outputs, process observations and the packaged helper are retained together for immutable archival.

## Verified encrypted archive

The complete failed experiment is preserved at `dev_archive_crypt:evidence/Lorvex/c301f032-task-clock-experiment/lorvex-task-clock-experiment-cfcfd80-c301f032.tar.gz`. The immutable bundle is 51,520,878 bytes with SHA-256 `b822ef3f32d10c2c79602036782aa1cc21dfc1563587a1e1aa1d243d493614c7`. It includes the genuine Git repository at `cfcfd80cf5a38e6418ad89d18743b2669aa8d255`, the exact candidate helper and test executable, frozen fixtures and observer, all six raw observations, functional logs and source equivalence receipts.

Encrypted upload and download succeeded. Independent offline restoration on a second host verified all 130 files, original file modes, genuine Git integrity and checkout, and all 354 product input hashes. Verification completed at 2026-12-07 17:06:28 UTC. The restore receipt has SHA-256 `98a3892ebf83647f9e411ef7ba1483ed1843271f604b150f1bdc6c57842fa4f5`.

Earlier extraction failures are retained in the evidence: one local extractor changed writable file modes, a private-directory check rejected inherited setgid, and the first Mac extractor omitted empty Git directories. Corrections affected only disposable restoration and its admission checks; the sealed archive, original sources, original helpers and test results remained unchanged. The final independent restore required no repeated network transfer. No originals were deleted.

Archival success does not change the failed performance qualification or authorize integration. The future paired baseline/candidate comparison remains subject to a real owner-coordinated resource window; no additional observations are implied by this receipt.
