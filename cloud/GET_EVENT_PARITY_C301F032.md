# Original public get_event parity observation

Asana: https://app.asana.com/0/0/1221263749049509
Owner: /root/lorvex_cloud, conversation conv-c301f03200624144b2dfbfffdd80bc58.

This commit contains test-only RED evidence against product source
784b84cfb3114d97754843d11bae89dc9e0e8318. It does not contain a product fix.

## Public authority and actual result

LorvexHanlinHost.get_event calls SwiftLorvexCoreService.getCalendarEvent,
CalendarTimelineQueries.getCalendarEvent, then the original row deserializer and
eventData serializer. The original getter checks canonical visibility; the raw
stored-row getter is intentionally reserved for mutation/sync readback.

The native observation runs Bootstrap, the original registry/Apply and public
getter. It passes 2 selected cases: the nine-fixture cohort and the independent
missing-cutover dependency control. The exact native-generated fixture is
calendar-event-lookup-parity-observation-v1.json SHA
445e3c7acc23f2d4578751452d1106d0abe842ff2f5a17a5001a7d94a77312e4.

The actual REST/MCP cohort is RED: 9 tests, 1 pass, 8 fail, zero skipped.
Five hidden stored decisions (cancelled, inherit, orphan, stale generation,
off-grid) return a successful cloud event. Three visible events return raw
same-day end_date strings although the original materialized public fields use
null. This mapping is directly preserved by SwiftLorvexCalendarDeserializers
(row.endDate?.asString) and LorvexHanlinHost.eventData (nil -> NSNull).
The missing-event control passes. Both HTTP transports run before assertions;
all database rows, receipts, clocks, audit and sequence remain unchanged.

This proves visibility and nine public semantic fields after casing conversion.
It does not claim full native/cloud wire-shape identity, an executed Apple host
test, complete application acceptance, or a deployment.

## Reproduce

Run the selected native CalendarEventLookupParityObservationTests through the
original cloud/native Swift package. LORVEX_EVENT_LOOKUP_FIXTURE_OUTPUT optionally
exports the fixture from the actual original query; the retained export above is
the authoritative frozen input for the HTTP proof.

Run the actual HTTP observation with:

    LORVEX_EVENT_LOOKUP_FIXTURE=cloud/fixtures/calendar-event-lookup-parity-observation-v1.json \
    LORVEX_EVENT_LOOKUP_FIXTURE_SHA256=445e3c7acc23f2d4578751452d1106d0abe842ff2f5a17a5001a7d94a77312e4 \
    node --test --test-reporter=tap --test-concurrency=1 cloud/script/calendar-event-lookup-parity-observation.test.mjs

All accounts, tokens and stores are synthetic/in-memory. No production user data
or historical helper is modified.

## Retained evidence

Absolute evidence root:
 /mnt/development/projects/gsd-lorvex-original-ui-20261206/lorvex-cloud-event-lookup-validation-c301f032

| Evidence | SHA-256 |
|---|---|
| native-observation-r2/result.json | a764b16865653e72f7cd5271deb2a5048d435c8fa8b030b07aceb0c0e6d2d04d |
| http-baseline-r1/result.json | 570b06ba1448676e9d79bfb76bd972b1b4be59f6684291d9354c3445c9e99fc1 |
| http-baseline-r1/test.tap | 368eab2719025b4c748015aba48daa846860982db13eeeef7a5e22e9c311f6d4 |
| baseline-parity-classification.json | 0a426be0475147c8edc45a59fd8ae4e84cb7e21c99f1f2bf42fc157ddb4fb874 |
| native-observation-r1/result.json (initial invalid fixture) | ac01883f13409f11cd371e7eb723ae0386df08cd2b4b7682b5d99633b040b8fd |
| missing-cutover-fixture-correction.json | ab7157aa2712d08e5bc775ab66240087570c5d21f8514995b1bcc2fcfac56d6d |

The initial native fixture tried to materialize a tail without its cutover.
Original Apply correctly deferred missingDependency. That failure is preserved;
the correction made it a separate dependency/no-row control and never invented
a stored hidden tail. No HTTP assertion was relaxed.
