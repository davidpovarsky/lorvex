# Cloud civil-date boundary

## Product change

The existing MCP date validator now rejects a year of 0000 before a write can
create a task, plan, calendar event or habit-completion record. The same shared
validator protects date-filtered reads. The existing error is "invalid_date".

The production change is one additional prefix check in cloud/tools.mjs
validDay. Its existing shape, JavaScript date round-trip, type checks, and all
other tool code remain unchanged. Positive four-digit years keep their existing
behavior, including 0001 and 9999. This is not a replacement date parser.

## Original contract and reproduction

The native authority is
apps/apple/core/Sources/LorvexDomain/IsoDate.swift: its ASCII YYYY-MM-DD
parser requires the year/month/day to round-trip through the original Gregorian
calendar. ValidationFormat.validateDateFormat delegates to that parser.
SyncPayloadContractRegistry uses that validator for civil-date fields in the
original versioned payload contract. The native task date parser and calendar
normalization also use that domain authority.

On the unmodified parent source, actual local HTTP MCP requests successfully
persisted these synthetic inputs:

| Public field | Persisted date | Original native snapshot result |
| --- | --- | --- |
| Task due_date | 0000-01-01 | Rejected |
| Task planned_date | 0000-12-31 | Rejected |
| All-day event start_date / end_date | 0000-01-01 | Rejected |
| Task due_date | 0001-01-01 | Accepted |
| Task due_date | 9999-12-31 | Accepted |

The immutable original helper was run against the actual account envelopes,
without rebuilding or changing native source. A separate differential test uses
one valid HTTP-created snapshot, changes exactly one task due, task planned or
calendar start date to year zero, and confirms that each original native call
rejects it. The unmodified positive snapshot succeeds.

Helper SHA-256:
348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8.

Its source manifest binds 334 files to source
674b7e2ccb5f3e49bafefdf4cab63a9c4572f419. Those files are byte-identical in
this branch. This is the existing Linux Swift helper, not a new engine or a
physical iPhone/iPad acceptance run.

## Focused verification

Command, with the immutable helper path supplied in the named environment
variable:

    LORVEX_CIVIL_DATE_NATIVE_EXECUTABLE=/path/to/original/lorvex-cloud-native \
      node --test --test-reporter=tap cloud/civil-date-contract.test.mjs

The native differential test explicitly skips if no helper path is supplied;
the recorded RED and GREEN runs supplied it and had zero skips.

| Source | Tests | Outcome |
| --- | --- | --- |
| Original tools.mjs, before any product edit | 16 | 12 failed, 4 passed |
| Candidate, identical test bytes | 16 | 16 passed |

The tests cover all shared date-validation callers: task creation, task update,
planning, event start/end, habit completion/uncompletion, event range reads and
habit-date reads. Every new refusal compares all original database tables,
sqlite_sequence, SQLite total_changes(), and the in-memory HLC state.
A corrected write can reuse the rejected request ID, writes once, and replays
without another mutation. Existing rich-content bytes and foreign-account rows
remain unchanged.

Controls preserve positive-year boundaries, early positive years, leap dates,
existing invalid-day/month/shape/type error codes, and the existing
clear_due / clear_planned precedence. Supplying a clear flag still ignores
the associated date value, as before.

The original native differential retains its own timeout of 15 seconds. No
timeout or production limit was changed. No previously accepted full native,
UI, load or endurance gate was repeated.

## Evidence and scope

Evidence directory:

    /mnt/development/projects/evidence/lorvex-civil-date-contract-ffe07f-20261204

It retains the baseline HTTP/native probe, exact input/output/error files,
original and candidate source hashes, the unchanged test source, complete
RED/GREEN TAP, source-manifest comparison, source gates and review receipts.

Original product SHA-256:
771359f79d889da3c6f9004b80b6f26fa2ec3d6a8e999d3e05664a53c3526b79.

Candidate product SHA-256:
bb6d0f325c21dfc10f5842698ddc84b7cd4b528cbb2a23997f94287e441e8d56.

Unchanged test SHA-256:
ea224c2928c0cf027446fc0c45973fc0e9d03a220d89046ea2ec548b827618ab.

Original RED TAP SHA-256:
b4b1c303f9fd6841dc43333bd9f21a5b57d7bffc9de2d50b35833a6143bb82b7.

Candidate GREEN TAP SHA-256:
55152224d7b217e754da0425f185cf6e72c862b81eceac20629a8993c4e07dc3.

The fix prevents new invalid date values through these tools. It does not
migrate existing stored rows, change sync ingestion, or establish exhaustive
parity for every historical civil date. Production deployment and physical
device acceptance remain separate.
