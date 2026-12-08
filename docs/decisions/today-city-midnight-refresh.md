# Today city-local day refresh

Asana: 1221270389225723, a child of Today 1221265633682806.

## Source-derived boundary

The original foreground provider task refreshes, then sleeps 900 seconds.
Its key tracks city, weather and sky settings, scene activity and locale.
The original solar validator rejects a cached solar day as soon as the selected
city enters a different civil day. The existing wait can therefore leave a
visible unavailable solar state until the next refresh. That scheduled wait
can add up to 900 seconds; provider latency, failures and OS scheduling are
separate.

This is a source-derived pre-existing boundary, not a native reproduction or
a regression from the separate shared-header timestamp candidate
`812301eff176579daeff0383127ff458e68656d8`.

## Correction

The same original `.task(id:)` owns the provider refresh and its single wait.
It captures the request instant and the completion instant, then uses the
original `HebcalDayTransport.dateKey` in the selected city's time zone.

If the civil day changed during the await, the next iteration refreshes
immediately. Otherwise the wait is the smaller of 900 seconds and the time
remaining until that Gregorian civil day ends. Foundation computes the day
interval in the selected zone, including 23-hour and 25-hour days; the code
does not add a fixed 86,400 seconds. Once the new day has been refreshed, the
ordinary wait resumes. With no selected city, the original wait remains 900.

The provider, cache, model-generation, RefreshKey and cancellation bodies
are byte-identical to the starting source. This change adds no UI clock,
repeating timer, provider engine, fabricated data, preference, view identity
or package revision. It does not introduce a separate wall-clock change
notification observer; the date-change test concerns the request/completion
interval of the existing task.

## Baseline and identical tests

The explicit baseline seam
`0291ad7f27b1ade088f734e7a92263536429cf25` extracts the original constant
900-second decision without correcting it. The product correction is
`8dedeac134ba6d55b77a587e09a5917565c81111`; the qualified source
`a6ff46d2eb98ad61624664135452a276b81050b8` also declares the permanent test
dependencies explicitly.

All ten repository XCTest methods are byte-identical between the extraction
baseline and qualified candidate. Their file SHA-256 is
`103e2572d8eeaf63bd38bab04167642c24b5777778ff3caadb91847712e861db`.

| Case | Required wait | Baseline | Candidate |
| --- | ---: | --- | --- |
| Ordinary same-day refresh | 900 s | Pass | Pass |
| Last wait before Jerusalem midnight | 15 s | Fail: 900 s | Pass |
| Fractional last second before UTC midnight | 0.25 s | Fail: 900 s | Pass |
| End of the 23-hour New York civil day | 30 s | Fail: 900 s | Pass |
| End of the 25-hour New York civil day | 30 s | Fail: 900 s | Pass |
| Provider await crosses city midnight | 0 s | Fail: 900 s | Pass |
| Request/completion moves to an earlier city day | 0 s | Fail: 900 s | Pass |
| No selected city | 900 s | Pass | Pass |
| Tokyo boundary differs from the UTC day | 20 s | Fail: 900 s | Pass |
| New-day refresh already completed | 900 s | Pass | Pass |

The tests use real Foundation date/calendar operations and the original pinned
ZmanimSolarCore sources at
`ffcee4a1a916377ac2639afe03d17ee439d8870d`. They do not fetch or manufacture
provider data, drive UI, replace stores, or advance an application clock.

## Actual Linux qualification

On 2026-12-08, the existing Swift 6.4.3 Linux toolchain compiled the exact
scheduling helper and repository tests with the original two ZmanimSolarCore
files. Both five-file harnesses differ only in the helper. Execution used
one compiler job and a 300-second bound for each source.

The first run executed all ten baseline cases: **3 passed, 7 failed, 0 skipped**.
Its overall controller result remains **FAILED_OR_INCOMPLETE** because a
post-test artifact check expected a `.xctest` filename. This toolchain's
actual SwiftBuild Linux output is a test runner plus `LorvexAppleTests.so`.

A separately reviewed continuation verified the retained raw baseline,
actual PIF dependency graph, ELF runner/test library and Foundation/XCTest
links, then executed only the pending candidate. It completed on
2026-12-08 at 07:53:59 UTC with **10 passed, 0 failed, 0 skipped**.
The baseline and permanent manifest command were not rerun. All five
continuation command groups closed naturally, and independent readback
confirmed source, inputs, binaries and the original failed receipt unchanged.

Evidence root:
`/mnt/development/projects/gsd-lorvex-original-ui-20261206/lorvex-today-city-midnight-validation-c301f032`

| Evidence | SHA-256 |
| --- | --- |
| Original overall failed receipt | `6ca457f1b09c63a346df5743308d863f78bbfe306d20e0106d685dd4928254ef` |
| Original baseline case log | `d3df558575d5d5da6b62292ccd4ce446dc5ac44196731e76ce988a46b079c353` |
| Composed baseline/candidate qualification | `c17bfdd3368e9cbba046388623e6ff567649eefdd97cee5e73865a82cd6f9274` |
| Candidate case log | `ea7f7b6875ab90e46ba93aff9e18dd6ca59674a86ed02c0b766ea168f29486a8` |
| Independent closed readback | `6fec8f15840ac088a019e687f1fb0f03c43ed73346591aa8916cce22e745a5b4` |

## Permanent Apple test wiring and limits

The checked-in cases belong to the existing SwiftPM `LorvexAppleTests`
target. Its direct dependencies include `LorvexTodayEnvironment` and the
existing pinned `ZmanimTodayEnvironment` product, which exports the original
`ZmanimSolarCore` module. The actual SwiftPM manifest command verified those
declarations and the existing test-discovery path. XcodeGen defines the
separate iOS UI test target; it does not execute this SwiftPM test directory.

This qualification proves the scheduling decision and **Linux Foundation**
behavior. The harness does not compile the rest of the Apple UI module or
the full SwiftPM Apple test target. Apple target compilation, native UI,
provider behavior and integration into the shipping candidate remain separate
gates. No SDK, Kit, Zmanim revision, original UI fixture, migration, wire
payload, weather engine or Oscar source was changed.
