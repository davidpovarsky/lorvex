# Calendar timeline read through the original store

The public Hanlin tool named `list_events` declares an inclusive day range.
Its original handler calls `loadCalendarTimeline`; that service uses
`CalendarTimelineQueries.getCalendarTimeline` and projects the event fields.
The cloud handler previously filtered raw synchronized rows by their authored
start/end dates. That omits recurring occurrences and timezone-shifted days and
does not apply occurrence decisions or durable series cutovers.

The separate native MCP `get_calendar_timeline` tool has additional paging,
address, privacy and cache fields. This change does not claim that its entire
wire contract equals the Hanlin tool. The seven original public-tool observations,
frozen fixture and RED evidence are documented in
[CALENDAR_TIMELINE_PARITY_OBSERVATION.md](CALENDAR_TIMELINE_PARITY_OBSERVATION.md).

## Authority and data flow

`cloud/calendar-timeline-read.mjs` captures the account timezone, calendar event
envelopes, calendar series cutovers, and the synchronized timezone preference in
one account-scoped SQLite read. It includes tombstones because the original
visibility and lineage rules require them. Unrelated tasks, habits, and
device-local provider mirrors are excluded. An empty canonical event account
returns an empty result without starting the helper.

The additive helper action is `read_calendar_timeline`, with command contract
`calendar_timeline_read_v1`. It uses the existing request structure:
`arguments.id` is the inclusive first date, `arguments.date` is the last date,
and `timezone` is the captured account fallback. Mutation context fields are
rejected. The original native validators validate dates, timezone and envelopes.

`NativeCalendarTimelineRead` opens the original disposable `Bootstrap.store`,
uses the original entity registry and `Apply.applyEnvelope`, and checks exact
captured row identity/version membership and an empty outbox before querying.
Original hard dependencies use a bounded progress pass; original soft references
keep their original visibility semantics. A lone occurrence decision can be
stored while the original query hides it when its master is unavailable.
Original repair/remap/skip outcomes never cause this read to generate a clock
or fulfill a persistent repair.

The original synchronized timezone preference wins over the account fallback.
The original query runs with provider access off because cloud envelopes are
canonical synchronized entities, not local provider mirrors. All recurrence,
timezone conversion, occurrence identity, visibility and sorting remain in that
query. The helper returns the original projected values and their source row
identity/version; the Node adapter validates the acknowledgment and combines
those values with the exact captured authored metadata.

| Returned field | Authority |
| --- | --- |
| `id` | Original visible occurrence ID |
| `event_id` | Original canonical event/master address |
| `series_id`, recurrence instance/generation/state | Original query metadata |
| Title, dates, clocks, all-day, source, location | Original timeline projection |
| Version and remaining authored metadata | Exact captured master or replacement payload |

A natural occurrence, including an inherit decision, retains the master's
authored metadata. A replacement retains its own stored decision metadata.
Dates and clock strings are checked only as original IsoDate/TimeOfDay wire
primitives; the adapter does not expand, sort, normalize or synthesize a timeline.

## Explicit compatibility and operational failures

The acknowledgment has exact contract, range and caller-timezone bindings.
Projected IDs must be unique. Each projected source row and version must exist
in the captured account; replacement/master relationships are checked before
authored metadata is attached. Unexpected response keys or malformed wire
primitives produce `invalid_calendar_timeline_response`.

| Original outcome | Public result |
| --- | --- |
| Materialized original timeline | Events and `truncated:false` |
| Schema outside original forward-compatible window, unusable operational HLC, required reconciliation | Explicit HTTP409 / MCP tool error |
| Invalid captured envelope/payload | Explicit HTTP422 / MCP tool error |
| Old helper lacks this action | Its genuine `canonical_transition_rejected` refusal |
| Spawn, process, JSON, SQLite, output or timeout failure | Existing explicit transport/error mapping |

No nonempty incompatible capture is silently returned as a successful raw-row
timeline. The unchanged canonical process transport retains its 15-second
deadline, input/output handling and error limits. The native action bounds the
capture to 100,000 envelopes and processes only calendar authority. There is no
production writer in this read path.

## Qualification

The immutable original x86 helper remains
`348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8`.
A different current helper must be source-qualified and packaged with its real
original resources. The calendar transport suite requires both executable paths;
an absent historical helper does not silently skip its refusal case.

The frozen seven-case public proof uses the exact original-native fixture
`f08d9ecaf147867dcb1f45d94d47b583074e0be1330adb8346533898ff92ee86`.
The initial baseline was 2 PASS / 5 FAIL. A first candidate run emitted 7 PASS / 0 FAIL
but its evidence collector failed on TAP-escaped recurrence JSON; the raw
output and separate collector-error addendum remain retained. Qualification
records child exit/source identity before parsing test summaries.

Native tests cover all frozen original observations, fallback timezone without
clock writes, replacement/inherit metadata, a deleted root with a surviving
tail, request/schema/clock fences, original repair rollback, original orphan
visibility and real SQLite error propagation. HTTP tests cover authored bytes,
restart, account isolation and a constant query bound, typed refusal, genuine
old-helper control/refusal, altered actual acknowledgments and operational
failure propagation through REST and MCP.

The initial native orphan fixture incorrectly assumed a hard dependency. Its
original 8 PASS / 1 FAIL source and log remain immutable. The corrected tests
independently execute original Apply/query to establish soft-reference
visibility, and retain reconciliation assertions using a genuine original
upsert-only timezone repair. Product behavior was not changed to fit that
incorrect fixture.

Released migrations001–008 and payload v5, existing009/010 migrations, the
original Apple core, production databases and previously qualified904 artifacts
are not edited by this change. Current helper/source identities are recorded
separately; a calendar deployment requires its own architecture, compatibility,
populated backup/restore and archive/readback qualification.

The original Capability gate permits one generation of forward-compatible parsing.
A fixture initially used schema7 as a refusal against local6; the real original
Apply correctly accepted it. The refusal now uses schema8, and a separate schema7
control asserts successful original projection with the captured schema/payload
unchanged. The immutable old-helper control runs before new calendar envelopes
are installed, and an actual empty-envelope command refusal separately establishes
the absent action. Initial 15 PASS / 2 FAIL transport output remains preserved.

The existing source-qualified runner supports `--scope calendar`: the seven
frozen public scenarios, the new native-reader transport contracts, and existing
calendar title/timing/civil-date contracts. It binds both helper identities and
all bundled resources. The `all` scope includes these public scenarios too.

Actual selected fixture follow-up passed3/3 with exit0 and both helpers unchanged:
http-reader-contracts-r2/result.json
SHA4927f42385d782e747d5556a1e1287cac2280b61cf6573ca2589b304a305040d.
Native two-case follow-up passed2/2, source and helper unchanged:
native-reader-r2/result.json
SHAd8ba208b96f95654d7d0c061f966c19d59bb9cdf20478a9251318649ec5dbf43.
Full source-bound package and affected calendar/legacy gates remain pending.
