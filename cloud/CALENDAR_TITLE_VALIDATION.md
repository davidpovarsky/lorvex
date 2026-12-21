# Calendar title creation boundary

The cloud `create_event` tool accepted whitespace-only and invisible-only titles.
The original native creation entry point, `CalendarNormalization.normalizeCalendarTitle`,
sanitizes one-line text and refuses an empty result. A calendar entry with no visible
name could therefore be created from ChatGPT even though the native creation path
refuses that input.

The cloud tool now uses the existing required-text presence guard for event titles.
This is one additional tool name in the existing validator. Valid authored title
bytes, calendar timing, optional description/location, original native engines,
stored legacy rows and synchronization contracts are unchanged.

## Actual evidence

- Original source: `a9ebf66`; tools SHA256
  `48943f8ececfb73e5bc68c22f5291b10d2835741837792f093f48bfa0a9e827f`.
- Unchanged new test SHA256:
  `7df25b4c8375f464f0465423a63958e64a3ffe677fb95562d387df37bc73038a`.
- Actual authenticated HTTP RED: two failed test functions, one valid-input control passed.
  The failures show that an invalid title was accepted before the change.
- GREEN: all 11 new and affected HTTP functions pass, zero skips. This comprises
  three title tests, four existing calendar-timing tests and four existing
  required-text tests. Counts are scoped checks, not full application acceptance.
- Seven blank/invisible title shapes now reject before any entity, change, receipt,
  audit, SQLite sequence or HLC mutation. Reusing a rejected request ID succeeds;
  replaying the accepted request adds no write, and a changed request conflicts.
- Seven visible title controls retain exact Hebrew/niqqud, Arabic, CJK, composed
  emoji, decomposed accents, directional marks, spacing and multiline bytes.
  Empty and whitespace-only optional calendar text remains allowed.

## Native probe and limits

A separate three-case actual cloud-to-native probe used the unchanged original
helper SHA256 `74ec0a77e3f82ce21be4317c4b2153b76816d5de44a5a672651434c85dbd33c7`.
The valid Hebrew event remains accepted. Whitespace-only and invisible-only event
creation now reject; a native action on the retained account succeeds in each case.

The original Apply layer also accepted those legacy blank-title records before
this change. This finding is an entry-point parity and visible-content defect;
it is **not** evidence of a native sync rejection or repair of historical records.
No Apply validator, parser, renderer or schema was modified. A setup-only Git
absent-ref exit-code assertion failed before test execution and is retained
separately; it is not included in the product RED count.

Raw RED/GREEN logs, original/fixed native probe output, helper identity and source
authority hashes are retained in the project evidence packet. Reproduce the
portable HTTP gate with:

```sh
node --test cloud/calendar-create-title.test.mjs cloud/calendar-temporal-contract.test.mjs cloud/write-text-validation.test.mjs
```
