# Public calendar event reads

The public `get_event` tool delegates visibility and the nine calendar fields to
the original `CalendarTimelineQueries.getCalendarEvent` query. The cloud adapter
captures only the account's calendar-event and series-cutover envelopes, then
uses the original registry and `Apply` in a disposable in-memory store. It does
not call a write command, mint a clock, repair a dependency, or read local provider
mirrors.

## Process contract

The additive native action is `read_calendar_event` and its command contract is
`calendar_event_read_v1`. The request identifies the captured event and supplies
the captured canonical envelopes. The result binds the same event ID and exact
captured source version. The adapter validates the complete response shape and
the original query's nine fields: `id`, `title`, `all_day`, `start_date`,
`end_date`, `start_time`, `end_time`, `location`, and `source`.

A missing, deleted, or canonically hidden event remains a public not-found result.
A missing dependency or reconciliation condition is explicit; the adapter does
not invent the missing row or claim that a partial materialization is complete.
Unsupported helpers return their real command refusal. Process, resource, and
SQLite errors propagate through the existing REST/MCP error mapping.

The public response preserves the captured raw fields outside those nine
semantic fields, including authored notes and the captured version. The nine
query fields follow the original native reader's behavior. This distinction
matters for timed events whose same-day end date is represented as null, original
Unicode canonicalization, and empty optional locations. The read never rewrites
the stored authored payload or an existing create receipt.

## Tests and independent reference data

`NativeCalendarEventReadTests` exercises the new native protocol with the
original store. `calendar-event-read-contract.test.mjs` exercises actual native
processes, authenticated REST/MCP, malformed responses, resource limits, durable
restart, and genuine refusals from pinned older helpers.
`script/calendar-event-lookup-parity-observation.test.mjs` reuses the unchanged
nine-case visibility and field observation that first demonstrated the bug.

The older creation contracts still require exact authored bytes, timing
validation, and idempotent create replay. Their three former whole-object
create/get comparisons now use independent observations from
`OriginalCreatedCalendarGetterTests`. That test directly invokes the original
Bootstrap, registry, Apply, and public getter, without using the new reader.

The input fixture `fixtures/calendar-created-event-input-v1.json` contains
nineteen actual cloud-created event envelopes from the existing valid-input
arrays. The frozen `fixtures/calendar-created-event-public-getter-v1.json` records
all nine fields returned by the original getter. The test assertion helper
requires the exact fixture hash and exact creation arguments, substitutes only
the current request's generated UUID, and checks every other response field.
Each public read also asserts that persisted rows, receipts, audit, sequences,
and HLC state remain unchanged. No JavaScript normalizer or date rule is used.

To run the focused JavaScript cases, use the actual packaged current helper via
`LORVEX_CANONICAL_CORE_EXECUTABLE`. The negative compatibility cases additionally
require the exact historical helpers through
`LORVEX_CALENDAR_OLD_NATIVE_EXECUTABLE`,
`LORVEX_EVENT_904_NATIVE_EXECUTABLE`, and
`LORVEX_EVENT_784_NATIVE_EXECUTABLE`. Their immutable hashes remain enforced by
the tests. The reproducible runner accepts `--scope calendar-event` for the
twenty-nine getter/creation cases and requires explicit `--event-904-helper` and
`--event-784-helper` paths, in addition to its current and original348 helper
arguments. The `all` scope has the same explicit requirement and includes the
frozen getter observations. Preflight verifies each immutable helper hash and
its actual resource closure; it never silently substitutes the current binary.
Use `--scope legacy` for the separate older task/habit/briefing/planned-time cases.

The public getter's canonical field shape is intentional. Creation and replay
still expose the unchanged authored payload, and sync payload v5/v6 stays
byte-compatible; the reader does not normalize the stored payload or rewrite
mutation receipts.

These changes do not alter migrations, versioned payload contracts, Apple
runtime sources, create-event behavior, or the canonical visibility query.
Deployment still requires the actual target-architecture helper, matching
resources and source manifest, affected HTTP gates, and a verified populated
backup and restore.
