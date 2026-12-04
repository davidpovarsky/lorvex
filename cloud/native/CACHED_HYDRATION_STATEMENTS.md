# Reuse prepared statements during original snapshot hydration

The native helper hydrates a fresh original Lorvex store for each invocation.
Profiling found repeated SQLite preparation in seven existing query sites. This
change uses the pinned GRDB `db.cachedStatement` API for those statements while
keeping their SQL, bound arguments, execution order and error wrappers intact.

| Original file | Query site | Maximum statement shapes per connection |
| --- | --- | ---: |
| LorvexStore/PayloadShadow.swift | getShadow | 1 |
| LorvexStore/RecurrenceExceptionsRepo.swift | replaceTaskExceptions DELETE and INSERT | 2 |
| LorvexSync/EntityRedirect.swift | get(sourceType:sourceId:) | 1 |
| LorvexSync/Tombstone.swift | getTombstone | 1 |
| LorvexSync/ApplyLww.swift | getLocalVersion and ApplyFk.rowExists | 19 + 6 |
| LorvexSync/ApplyCollision.swift | readLocalDeviceIdentity | 1 |

The dynamic SQL cases still come from the same closed entity/table switches.
No caller data becomes an SQL identifier. At most 31 additional statement shapes
are retained per connection; savepoint SQL is unchanged and is not cached here.

This caches prepared statements, not rows or query results. Each execution
rebinds its original arguments and reads the current transaction. GRDB owns the
cache on its serialized Database queue. `Row.fetchOne` copies a result and
releases its cursor before the caller maps it or recurses. Failed statements are
evicted by GRDB; a later call prepares a usable statement. Connection closure
releases its statement cache. Validation, HLC observation, foreign keys, LWW,
repairs, transaction/savepoint boundaries and the invocation-local transport
validation session are unchanged.

## Verification

The isolated source baseline is fe0eed219b1def469e7e3fc633b23d588e3b02e7.
All six original files matched the active owner source 0c800311 before these
changes. SQL literal multiset comparison, accounting for Swift multiline-string
indentation, found identical SQL text and counts in all six files. The source
diff preserves bind values and exception handling.

The Linux helper passed 27/27 native tests. Four focused cases cover changed bind
keys, read-after-write, rollback, constraint failure followed by successful
reuse, original Apply version/FK outcomes, and separate database connections.
An initial test changed an envelope identity without its payload identity and
correctly hit the original validator; that fixture failure is retained, and the
corrected fixture passed without further production changes.

The actual gateway/helper passed 26/26 tests. Nineteen full-snapshot cases matched
the previous sealed helper: 18 exact stdout/stderr byte comparisons and one
historical add-dependency case whose original wall-clock created_at was validated
against its execution interval and only then normalized. Original error classes,
mutations, clocks and all other result bytes matched.

Candidate deployment helper SHA-256:
`74ec0a77e3f82ce21be4317c4b2153b76816d5de44a5a672651434c85dbd33c7`.
Its unstripped profiling counterpart from the same source dispatch is
`84c2b8b8bb19b69ba94ff1833cf20daf85affac6b354115259efb97e94b76362`.

## Same-input performance observations

All acceptance probes retain the original 15,000 ms deadline and 32 MiB input
limit. These are isolated synthetic GCP-host observations, not Apple or physical
device acceptance. The competing agent's compilation was held only during the
timed measurement window. No accepted soak campaign was repeated.

| Full-snapshot case | Previous validation-session helper | Statement-reuse helper |
| --- | ---: | ---: |
| 5,000 tasks, one task tombstone | 11.403 s, pass | 9.393 s, pass |
| 10,000 tasks, one task tombstone | Deadline | Deadline |
| 5,000 tasks, checklist for every task | Deadline | 12.888 s, pass |
| 10,000 tasks, checklist for every task | Deadline | Deadline |
| Malformed final task in 10,001 envelopes | 4.828 s, same NativeError | 4.384 s, same NativeError |

Peak RSS for malformed-last input was 93,352 KiB, compared with 93,032 KiB for
the previous helper. The 20,001-envelope dense case reached 130,872 KiB before
the original deadline, compared with 126,072 KiB previously. These samples
include differing amounts of completed hydration work, so the delta is not a
standalone measurement of statement-cache allocation.

A new 99 Hz / 64 KiB-stack profile of the same full 1,000-task-plus-tag input
captured 185 samples. SQLite preparation appeared in nine samples, with none
attributed to the seven replaced query sites. Remaining preparation appeared in
schema initialization and task reconciliation. The prior 240-sample profile
predates both validation-session reuse and this SQL change; it attributed 29
preparation samples to these seven sites. Inclusive categories overlap and must
not be added or treated as a wall-time benchmark. The new trace also observes
original transport contract computation and memo lookup during Apply, matching
the intended reuse without skipping stateful validation.

The general 10,000-task performance gate remains open for the tombstone and
dense-checklist full paths. The snapshot selector is unchanged by this commit.

Evidence includes build9 dispatch/result/log, sql-cache2-edit-proof.json,
sql-cache2-sql-identity.json, sql-cache2-correctness-results.json and raw 19-case
outputs, mixed-sql-cache2-bound-probe.json, sql-cache2-memory.json, and the original
perf data plus demangled stacks and attribution. All failures and prior sealed
binaries remain available. No production server/database, SDK pin, Apple build,
or other agent's source tree changed.
