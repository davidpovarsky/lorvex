# Cloud calendar timing contract

The cloud `create_event` endpoint previously published temporal combinations that the original native sync reader rejects: missing timed start clocks, reversed clocks within one day, timed multi-day spans without an end clock, and all-day events carrying clocks. A reported successful write could therefore fail when another device applied the calendar event.

## Original contract

The authority remains the original `CalendarEventTiming.fromFlatFields` in
`apps/apple/core/Sources/LorvexDomain/Calendar.swift`, consumed by
`LorvexSync/ApplyCalendarEvent.swift`. The native MCP creation boundary is
`apps/apple/Sources/LorvexMCPHost/CalendarToolHandlers.swift`.

The native MCP boundary defaults omitted `all_day` to false. Explicit all-day input discards supplied clocks. The cloud endpoint now uses those same rules, retaining its existing field schema and date storage shape.

- Timed events require `start_time`.
- Timed events ending after the start date also require `end_time`.
- An end clock on the same date must be greater than or equal to the start clock.
- All-day events store null start and end clocks.
- Equal endpoints, point-in-time events and overnight multi-day spans remain valid.
- Existing date and clock format checks still apply to timed input.

No calendar engine, schema migration, native renderer or event title policy was added. Valid authored titles, notes, location and multilingual text retain their existing behavior.

## Verification

Source parent: `cb18105f939abfe0ba9a70415cdf53f36b3e8905`.

The new `calendar-temporal-contract.test.mjs` calls the actual authenticated HTTP MCP endpoint against a synthetic account. Before the fix, three of its four test functions failed; the valid timing matrix already passed. After the fix, all four pass, together with the four existing required-text HTTP regressions (eight functions, zero skips).

The calendar matrix includes ten rejected shapes, four all-day normalization inputs and eight valid native timing forms. It compares entity rows, sync changes, request receipts, audit rows, SQLite sequences and in-memory HLC state before and after each rejection. It also proves that an invalid request ID remains reusable, a successful retry creates no further write, and a changed request body conflicts.

Immutable raw RED and GREEN logs are retained with the project execution evidence. Their SHA-256 values are:
- RED: `33307e2642deb85a58500b8435fa85428dbadcae6ed3dfaa2e29be25abfc6478`
- GREEN: `93084fc40d7620fb79145db75ae029de50c4f1d50f5b85ee2469072ab05bee91`
- Test source: `aed9dcd19e51b10836c63d0197798a4fd00756fe29dc4a1777382f9dfd534408`
- Fixed cloud tools: `395aff7176e00332102dd814e7ed5b740cee4b78416585ef4bd495bcbf5a1bc3`

This evidence covers the changed cloud boundary. It does not replace current-source device synchronization, the native 28-test release gate, production activation or TestFlight acceptance.
