# Today city-local day refresh

This work is separate from the shared header timestamp candidate `812301eff176579daeff0383127ff458e68656d8`.
The original app and its existing UI cases remain frozen during qualification.

## Source-derived boundary

The original foreground provider task refreshes, then sleeps 900 seconds.
Its key tracks city, weather and sky settings, scene activity and locale.
The original solar validator rejects a cached solar day as soon as the selected
city enters a different civil day. Therefore the existing wait can leave a
visible unavailable solar state until the next refresh. The scheduled wait can
add up to 900 seconds; provider latency or failures are separate.

This is a source-derived pre-existing boundary. No native reproduction or
regression from the header timestamp change is claimed.

## Baseline seam and deterministic acceptance

The baseline commit extracts the original constant 900-second wait into
`TodayEnvironmentRefreshSchedule`. The task and original providers, cache,
model generations, cancellation boundary and ordinary cadence remain the
same. Two explicit wall-clock reads supply the original request instant and
the completion instant to this pure decision; they create no additional timer.

The ten identical XCTest cases cover normal cadence, no selected city, local
midnight, fractional seconds, 23/25-hour civil days, a provider await crossing
midnight, a backward date change, a city different from the device zone, and
a completed refresh at the start of a new day. They use the pinned original
`HebcalDayTransport.dateKey` and real Foundation calendar behavior. They do
not fetch or manufacture provider data, drive UI, replace stores, or advance
the app clock.

Planned baseline behavior is 3 passing controls and 7 failing boundary cases.
This is a plan, not a result. Apple compilation and execution require the
separate source-bound resource and ownership admission.

The product correction shortens only the existing task's wait
to the next Gregorian civil-day boundary in the selected city's time zone,
and immediately refreshes when the original request day differs from the day
after an await. A successful new-day refresh resumes the ordinary cadence.

Asana: 1221270389225723 (child of Today 1221265633682806).
No SDK, Kit, Zmanim, migration, wire, provider, weather engine or Oscar source
changes belong to this work.

## Source qualification boundary

Baseline seam: `0291ad7f27b1ade088f734e7a92263536429cf25`. The correction changes only the
pure wait decision and this note relative to that baseline. All ten test
methods and their original day-key calls remain byte-identical. The original
`.task(id:)` still owns cancellation and the single wait; no clock, provider
request, cache key, generation counter, view identity, or preference changes.

Apple RED/GREEN execution is pending a reviewed, bounded source-bound
harness using these exact files and the two original pinned ZmanimSolarCore
source files. Such execution qualifies this scheduling decision and actual
Foundation/day-key behavior; it does not claim a native UI or provider pass.

## Permanent test dependency wiring

The ten checked-in cases belong to the existing SwiftPM `LorvexAppleTests`
target. Its direct dependencies explicitly include `LorvexTodayEnvironment`
and the existing pinned `ZmanimTodayEnvironment` product, which exports the
original `ZmanimSolarCore` module. XcodeGen defines only the separate iOS UI
test target and does not execute this SwiftPM test directory. No XcodeGen
source, product dependency, package revision or lockfile changes are needed
for this unit-test dependency declaration.

The bounded Linux harness compiles the exact scheduling helper and test file
with the two byte-identical original `ZmanimSolarCore` sources. It proves
Linux Foundation and policy behavior only. It does not compile the remaining
Apple UI module or qualify the full SwiftPM Apple test target.
