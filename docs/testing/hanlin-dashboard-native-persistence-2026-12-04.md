# Live Hanlin dashboard native persistence acceptance

This is one new phone EN acceptance method for the live Lorvex Hanlin overview.
It is separate from the original visualization, SDK and rich editor acceptance
suites. Adding or compiling this fixture does not mean that its native case ran.

## Source and write routes

The fixture enters the original assistant through hanlin.open and dismisses
the existing model settings with Cancel. It never sends a model request, seeds
demonstration data, replaces the Core service or uses an in-memory database.

It creates two ordinary tasks through the dashboard's existing
MobileVisualTaskCreateSheet. It persists each task's actual ID in its evidence
receipt immediately after the ID is discovered. Task labels identify the unique
fixture titles; no priority or status is parsed from a subtitle.

Status and priority are selected through the accessible domain bucket buttons.
This covers bucket selection, not coordinate gestures on a chart. The selected
rows must carry the same task IDs as the original database. The first task's
normal priority is intentionally absent from the original detail rows: the
fixture uses Add Detail, Priority, High priority, and the original field editor's
Done action, then verifies the resulting priority row. It does not edit rich
content or change the original editor.

Completion and reopening use the dashboard's original canonical task action
adapter. A cold relaunch terminates the actual app process, launches it again,
and opens the assistant normally. It verifies persisted completion and priority
in both the dashboard and original task detail before reopening the same task.

## Independent persistence observations

A separately reviewed private controller creates one fresh, uniquely named owned
phone simulator and invokes only
HanlinTaskOverviewPersistenceTests/testLiveDashboardBucketsAndCanonicalEditsPersistAcrossColdRelaunch.
It consumes the exact frozen App and UI test products from the same combined
build as the new Calendar fixture. It does not run the original suites or perform
a second build.

The dashboard observer reuses the hash-bound qualified Lorvex AppGroup reader:
the original group.com.itorah.lorvex container and Lorvex/db.sqlite, opened
with SQLite URI mode=ro, query_only=ON, a consistent read transaction, zero
SQL writes, and rollback. The shared generic typed-value helper does not select
a database path or schema. Each request binds source SHA, owned simulator,
checkpoint nonce, role and exact task IDs. Every raw read and request is retained
before semantic validation, including failed reads.

Checkpoints cover the two created tasks, bucket selection, the priority edit,
completion, manual refresh, cold relaunch, task reopening, and a final refresh.
The observer compares full typed task rows and verifies that the control task
and its coalesced outbox entry stay unchanged. Actual writes must produce the
original canonical upsert payload and version, one matching human audit entry,
and the original local change sequence increment. Outbox coalescing is checked
by payload/version changes rather than by assuming its row count grows.

Filtering, refresh and cold relaunch must preserve task, outbox, relation, audit,
local-counter and schema hashes. The priority update may change only the
original priority/content-version/update stamps; status transitions may change
only their original lifecycle/schedule/update columns. The final source review
must bind these expectations to the unchanged original write implementation.

## Evidence and limits

The method keeps PNGs, the actual accessibility tree, per-step receipts and exact
task IDs, including on failure. The controller preserves the XCTest result,
original logs, frozen product hashes, every checkpoint and the owned simulator,
and shuts down only that simulator on either result.

The first allocated profile is phone EN. This fixture does not establish Hebrew,
iPad, multiple windows, keyboard/VoiceOver completeness, AI inference, full rich
editor acceptance, arbitrary chart gestures, release readiness or the original
full-suite result. Those remain separate acceptance responsibilities.
