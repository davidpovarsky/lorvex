# Lossless projection wire eligibility

Projection is an omission optimization around the original native engine.
An omitted row must be valid at the original transport boundary as well as
independent of the retained entity graph. The cloud ingress validator alone
does not establish that condition.

## Preserved counterexamples

Independent review found eight actual full-versus-projected disagreements at
the component checkpoint: both a plain task and a checklist, with each of:

- A device ID containing 70 Hebrew letters: JavaScript length 70, but 140 UTF-8
  bytes, beyond the original SyncEnvelope cap of 128 bytes.
- An unpaired surrogate in device_id: accepted as a JavaScript string, rejected
  by the original native JSON decoder.
- A raw integer field encoded with a decimal point: JSON.parse erases the
  distinction between 1 and 1.0, while the original JSONValue parser preserves
  it and the payload contract requires an integer.
- A discarded earlier duplicate-key value nested beyond the original depth
  cap of 32: JSON.parse keeps only the later value, while the original raw
  envelope scanner still sees the deep earlier value.

The task device-ID counterexample was also reproduced with the published
69547eb4 selector and its original immutable helper. The older 37-test and
12-large-action receipts are preserved as historical evidence; they are not
relabeled as final wire-correctness proof.

## Conservative prerequisite

Before either a task or checklist can be omitted, the shared guard requires:

1. device_id is well-formed Unicode and occupies at most 128 UTF-8 bytes.
2. The raw payload is exactly equal to JSON.stringify(JSON.parse(payload)).
3. The payload is flat and consists only of null, number, boolean and string
   values; every key and every string value is well-formed Unicode.

The existing current-schema allowlists still enforce all field types,
identity/version coherence, safe integer bounds, lifecycle invariants and
component/reference closure. The original task UUIDv8 and recurrence checklist
uniqueness barriers remain.

Exact raw round-trip excludes duplicate keys, discarded deep values, changed
integer spelling, negative-zero normalization, precision-changing literals and
changed escape spelling. The flat-value requirement bounds admitted structure;
the all-string scalar check also excludes a literal escaped lone surrogate
that JSON.stringify could otherwise preserve exactly. The Unicode-aware
surrogate expression accepts valid supplementary scalars, including emoji.

Valid but noncanonical encodings remain in the original native snapshot with
their owner component. The selector does not normalize or reject their data.
There is no new JSON parser, mutation engine or change to the native helper.

## Focused evidence

The corrected selector passed 44 gateway tests with no skips, using the
unchanged immutable helper from the SQL-cache checkpoint. Seven new functions
add 33 exact full-versus-projected native comparisons. They cover the eight
counterexamples, exponent and negative-zero spelling, valid duplicate keys,
pretty JSON, escaped keys, every task text field and checklist lone surrogates,
and the 128-byte Hebrew/emoji device boundary. Four real gateway rejection
checks preserve entity, change, audit and receipt tables exactly.

Original Swift outbox payloads for tasks, checklists and reminders pass the raw
round-trip condition. All 35,003 original frozen envelopes also pass; these
contain 35,000 task/checklist rows and three tags. Exact selector output is
unchanged for all four frozen 5k/10k tombstone/dense-checklist inputs. That is
an eligibility proof, not a new latency measurement.

Evidence directory:
/mnt/development/projects/evidence/lorvex-cloud-performance-ffe07f-20261204

- component-wire-red.json and published-v2-device-wire-red.json: actual failures.
- wire-guard-writer-format-proof.json: original writer and frozen-input format.
- wire-correction-dispatch.json, wire-correction-result.json and
  wire-correction.log: corrected source/binary binding and 44 passing tests.
- wire-correction-frozen-selection.json: exact old/new selection equality.
- wire-correction-verification.json: source authorities and receipt hashes.

The helper SHA-256 remains
74ec0a77e3f82ce21be4317c4b2153b76816d5de44a5a672651434c85dbd33c7.
A combined-source build and two affected frozen 10k actions have their own
acceptance gate. No production deployment, Apple acceptance or TestFlight
completion is claimed by these cloud checks.
