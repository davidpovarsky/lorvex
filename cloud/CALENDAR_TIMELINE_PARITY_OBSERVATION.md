# Original public calendar-read observation

This is a source-bound negative acceptance fixture for `list_events`, based on
`904b41f6a8a7776e500e9ef482a596ab7023844f`. It introduces no product change.
Asana: https://app.asana.com/0/0/1221261155359507 (Cloud05; cross-linked QL12-FLOW).

## Public authority and actual execution

`LorvexHanlinToolCatalog.list_events(from,to)` dispatches through
`LorvexHanlinHost.list_events` to `loadCalendarTimeline`; the service calls the
original `CalendarTimelineQueries.getCalendarTimeline`. Its original deserializer
and `eventData` map nine public fields. The observation executes the original
Bootstrap, EntityApplierRegistry, Apply and timeline query on Linux. The Apple
handler and field mapping are source-bound, not an Apple runtime execution claim.

The original MCP tool `get_calendar_timeline` is a separate richer contract with
paging, provider/privacy/cache information and stable source addresses. Its use
of the same service corroborates the authority; its entire wire contract is not
being equated with `list_events`. All fixtures are synthetic synced canonical
calendar events, durable cutovers and an explicit UTC preference. No device-local
provider mirror or EventKit availability is populated or claimed.

## Retained results, 2026-12-07 21:49 UTC

One selected native XCTest passed, exercising all seven scenario assertions.
Its emitted exact envelopes were pushed over authenticated HTTP into the original
CloudStore. Both MCP and REST produced equal responses, every captured payload,
schema and version remained exact, and every read preserved all database tables,
receipts, audit, HLC and sequences. The public comparisons then yielded:

| Scenario | Native event count | Cloud count | Original HTTP result |
| --- | ---: | ---: | --- |
| Empty canonical window | 0 | 0 | PASS |
| Plain original timeline order/projection | 2 | 2 | FAIL |
| Daily master before query window | 3 | 0 | FAIL |
| Timezone crossing query day | 1 | 0 | FAIL |
| Cancelled, moved replacement and inherit | 2 | 3 | FAIL |
| Durable cutover partitions lineage | 3 | 1 | FAIL |
| Inclusive multiday all-day control | 1 | 1 | PASS |

The Node run actually executed seven tests: two passed and five failed, with no
skips/cancellations. Its default spec reporter used Unicode summary lines. The
first collector expected TAP summary lines and therefore recorded empty counts.
That original receipt and raw log remain unchanged; a separate hashed addendum
classifies the actual reporter output. No replay or assertion modification was
used to obtain the count.

The HTTP comparison translates existing cloud snake_case field names to the
same nine Hanlin fields, identifying synced calendar_event rows as canonical.
It implements no recurrence, identity generation, ordering, timezone arithmetic,
Unicode normalization or provider behavior in JavaScript.

## Reproduction

Run the selected `CalendarToolParityObservationTests` with the installed Swift
6.4.3 toolchain, original native package and owned scratch path. Set
`LORVEX_CALENDAR_PARITY_FIXTURE_OUTPUT` to a new evidence file. Require actual
XCTest success, then pass that file and its exact SHA-256 through
`LORVEX_CALENDAR_PARITY_FIXTURE` and
`LORVEX_CALENDAR_PARITY_FIXTURE_SHA256` to:

```sh
node --test --test-concurrency=1 cloud/script/calendar-timeline-parity-observation.test.mjs
```

The checked-in `fixtures/calendar-public-parity-observation-v1.json` is the exact
native-generated fixture, not manually calculated expected recurrence. The
adjacent evidence JSON binds original source paths, hashes, job receipts and
reporter correction. Raw evidence is retained under
`/mnt/development/projects/gsd-lorvex-original-ui-20261206/lorvex-cloud-calendar-validation-c301f032`.

All 355 qualified helper product inputs were unchanged for this observation.
The 904 habit deployment package, immutable original helper, released payload v5
and migrations remain unchanged. No production deployment, Apple UI acceptance,
performance acceptance or fresh rerun of 110/399/950 is claimed.
