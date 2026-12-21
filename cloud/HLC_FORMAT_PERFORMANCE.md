# HLC decimal formatting: compatibility and pending performance measurement

Status: the original formatter passed the five new compatibility tests. The candidate passed 39 tests and a separate, gap-only selection of 11 tests, for composite coverage of all 45 existing HLC tests plus the five new tests. A combined Linux helper build and matched full-snapshot performance measurements remain pending. No speedup or deadline improvement is claimed.

## Why this change exists

A retained Linux full-snapshot diagnostic for 1,000 mixed records contains 19 of 185 sample stacks in the original HLC description formatter, including Foundation variable-argument and CFString formatting. The diagnostic receipt is `84c2b8b8`; its manifest `90725468` binds `Hlc.swift` `5a3529a3`. The same formatter is present in qualified helper `c230fb9f`, manifest `3a8784df`, and this change's base `41ae6164`.

The sampled helper had the recorded SQL cache changes in its source closure; this is not a claim of a clean historical commit build. The profile identifies work to investigate. It is not a current 10,000-record benchmark or an estimate of end-to-end improvement.

## Implementation and preserved behavior

Only `Hlc.description` changes. The physical `UInt64` and counter `UInt32` are converted to decimal strings and prefixed with enough ASCII zeroes to meet the original minimum widths of 13 and 4. Both underscores and the stored suffix are unchanged. Values wider than those widths remain untruncated, including values reachable through the existing internal unchecked construction seam.

The constructor, clock generator, parser and canonical parser, Codable implementation, comparison logic, operational ceilings, Apply validation, SQLite behavior, and client wire protocol remain unchanged. The formatter has no mutable state or cache. The original shared Swift HLC type remains authoritative.

The candidate source hash is `b6964722`; the original formatter hash is `5a3529a3`. The source proof mechanically restores the exact original file by reversing only the description-body replacement.

## Executed compatibility evidence

The new `HlcFormattingCompatibilityTests` file, hash `06e22c4c`, uses the two exact former Foundation expressions as an independent byte-level oracle. Its five methods cover every legal counter at four physical boundaries, decimal-width transitions, normalized suffixes, unchecked unsigned maxima and over-width values, authored Unicode suffix bytes, deterministic canonical/Codable round trips, and malformed-input error precedence.

These checks ran through the original standalone core package on macOS with Apple Swift 6.4 and Xcode 27, using the original GRDB 7.11.1 pin. They are functional correctness evidence, not Linux latency measurements.

| Phase | Actual selection and outcome | Immutable receipt / raw log |
| --- | --- | --- |
| Original formatter | Five new compatibility methods passed on the original product plus the added fixtures. | `eb6dcc16` / `ec9963d2` |
| Candidate first selection | 34 existing `HlcTests` methods and the five new methods passed; Swift exited zero. The outer acceptance counter correctly failed because it expected 50 selected methods. | `45ea04bc` / `c92140c8` |
| Candidate missing selection | The 11 existing `HlcStateTests` methods passed in a separate gap-only run. No first-selection method was repeated. | `119c8ac1` / `2e250fb4` |

The unchanged original test file `d2d9f913` contains two classes: 34 methods in `HlcTests` and 11 in `HlcStateTests`. The first selector omitted the latter class. The failed counter receipt is retained as a failure, and the source-only review that missed this class split is explicitly qualified. The corrective runner changed only the selector, expected names and evidence bindings; test assertions and product bytes were unchanged.

Candidate coverage is therefore **39 + 11 composite coverage**, not one 50-method run. All source inventories match across the two candidate runs. The original five-method run is an original-product baseline with added regression fixtures, not an untouched repository tree.

Both original and candidate Products were copied to independent immutable locations after owned process/session closure. Full source/copy/source metadata and content comparisons passed, including independent regular-file inodes. Original preservation is `2947ae85`; candidate preservation is `4a5521b3` with manifest `d4e7bfea` (143 regular files, 207,211,697 bytes). The 32-file logs, manifests, runner and preservation packet is bound by transfer receipt `cb71f632`. No test was rerun to produce that packet.

## Remaining helper and performance gates

The next helper must use the unchanged `cloud/native/build.py` packaging gate. The coordinated source plan combines this formatter with the separately reviewed daily-briefing reader checkpoint `f67f3a0f`, running the original 54 helper methods plus its 13 new reader methods in one build. That helper, its runtime qualification, the reader's actual HTTP acceptance, and any subsequent performance results require their own exact source and artifact bindings.

Existing x86 helper `c230fb9f`, original `674b7e2c` ARM 39-method evidence, the ongoing `a8deb710` ARM 54-method job, and the accepted Apple habit tests on `134ae928` keep their original source attribution. They are not builds of this formatter change.

Any end-to-end comparison must reuse identical frozen full-snapshot workload bytes and the original 15-second deadline. It must record censored timeouts, host conditions, semantic output and mutation comparisons, and rejection behavior. Dense or full-fallback 10,000-record performance remains open until measured. No Oracle, production, UI, TestFlight, or 24-hour soak result is asserted here.

## Scope

- `apps/apple/core/Sources/LorvexDomain/Hlc.swift`: description body only.
- `apps/apple/core/Tests/LorvexDomainTests/HlcFormattingCompatibilityTests.swift`.
- This document.

There are no package, schema, SDK, Node selector, authorization, or other clock-behavior changes.
