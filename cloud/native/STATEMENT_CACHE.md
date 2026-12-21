# Reuse prepared statements in canonical task hydration

A sampled Linux profile of a 1,000-task full cloud snapshot with a tag showed
about 46% inclusive CPU in SQLite statement preparation. The task insert and
task snapshot lookup repeatedly prepared the same SQL for every row.

The original Sync engine now asks the pinned GRDB connection for cached
statement handles for task insert, task update, and `TaskSyncRow.load`.
The SQL strings and all statement arguments are unchanged. Every invocation
binds its complete arguments. Row fetches copy their result before closing the
cursor; no cursor or statement is shared across database connections. Apply
validation, savepoints, conflict handling, recurrence repairs, outbox emission,
and the cloud transaction protocol are unchanged.

The source closure under `apps/apple/core/Sources` and `cloud/native` was
identical between the d041d212 baseline and the newer 0c800311 owner source
before this patch. SDK pins and renderer code are outside this change.

## Verification

The rebuilt native suite passed 15 tests. Three actual-helper differential
tests passed for projected/full lifecycle output equality, malformed-record
rejection, and detached-HLC retry after rollback.

Ten scenarios were checked against preserved native receipts from source
4a1f2418. Nine matched their original outputs or refusal codes exactly. The
remaining dependency-creation scenario uses the original host wall clock for
its new edge's `created_at`; that timestamp was checked against the current
execution window, and every other byte and HLC matched the original receipt.
The initial comparison failure caused solely by that historical timestamp is
retained in the development evidence.

After caching, a second 1,000-task profile recorded about 3.859 seconds of CPU
against the earlier 4.525 seconds; inclusive SQLite preparation fell to about
14%. These are sampled profiles, not a latency guarantee.

Identical frozen mixed-account inputs retained the original 15-second helper
deadline. The 5,000-task plus tag input returned successfully in 14.779 seconds.
The 10,000-task plus tag input still timed out. This patch removes measured
repeated work but does **not** close general mixed-account performance. The
conservative snapshot projection and the separate account-HLC covering index
remain independent optimizations.
