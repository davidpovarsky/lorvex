# Native optional task metadata remains valid for sync

## Change

The original sync applier validates task `ai_notes` and `raw_input` with
`ValidationText.validateBody`. The original create and update preparation
paths already sanitized those fields and enforced their own limits, but accepted
nonempty whitespace. Such a local write could enter the real outbox and then be
rejected by the original applier.

The two original preparation paths now apply the original
`ValidationText.isVisuallyEmpty` predicate after their existing metadata
limits. Only nonempty, visually empty values are rejected. The typed error names
the actual field. The existing sanitizers, scalar and escaped-byte limits,
validation order among those limits, nil/clear/exact-empty semantics and
rich-content behavior remain in place.

Production changes are confined to:

- `apps/apple/core/Sources/LorvexWorkflow/TaskCreatePrepared.swift`
- `apps/apple/core/Sources/LorvexWorkflow/TaskUpdatePreparation.swift`

The applier, domain validators, storage schema, app UI, Hanlin SDK and cloud MCP
tools are unchanged. The dedicated `TaskAiNotes` append path already trims and
rejects blank input and is outside this change.

## Actual original-engine proof

Base: `7227e39d6f44d0019f4ce474bc9fd4df64025315`.

`NativeOptionalMetadataInvariantTests` uses the real Workflow, SQLite,
Outbox and NativeExecutor/Apply implementation. The six test functions cover
48 writes:

| Coverage | Writes |
| --- | ---: |
| Three whitespace/scrub cases, two fields, create and update | 12 |
| Create: unset, clear, exact empty, invisible-only and visible Unicode | 12 |
| Update: omitted, clear, empty, invisible-only and visible Unicode | 10 |
| Original scalar/escaped-byte limits and cross-field error order | 8 |
| Exact original maximum values, both writers | 6 |

The clean original RED run executed all six functions: two failed and four
passed, with 54 expected assertions and no unexpected errors. All 12 affected
writes were accepted by the original writer and then rejected by original Apply.
The same test source passed all six functions after the guard change:
48 write scenarios, zero failures, 15.595 seconds of test runtime.

Rejected writes compare all actual migrated SQLite tables byte-for-byte,
including tasks, outbox, checkpoints, database identity and persisted HLC
metadata. A separate pristine fixture also proves that the failed call consumes
no native HLC tick. The rejected update attempts to change title and clear rich
content; both changes are prevented. The retained snapshot then passes original
Apply.

Positive cases verify original Unicode sanitation, Hebrew/Arabic/Indic text,
joiners, emoji, decomposed input, multiline text, and rich/component-state bytes.
Existing `ai_notes` limits remain 50,000 Unicode scalars and 80,000 escaped
bytes; `raw_input` remains limited to 2,000 scalars. Explicit empty wire values
retain the original historical Apply clear behavior.

## Evidence

Preserved execution files:

`/mnt/development/projects/evidence/lorvex-native-metadata-invariant-ffe07f-20261204`

- `red2-start.json`, `red2-result.json`, `red2.log`
- `green-start.json`, `green-result.json`, `green.log`
- `product-edit-proof.json`, `native-source-binding.json`, `receipt.json`
- `fixture-compile-correction.json` and the original compile-only attempt

Clean RED log SHA-256:
`a5c6d03c79a2d6d3adab63e311f419164639dd3c59009d4258538787901ddd53`.

GREEN log SHA-256:
`2f8534c9cc2847c56fed043f548d12b217e5ea94c07179603cbb7178b58bd9d3`.

Test SHA-256, identical in clean RED and GREEN:
`e1ac4d6a5380cba1854c4ffb83a14ab22085aa03ddc623fffb2be8706d383690`.

An initial test-only compilation failure from a shadowed fixture factory name
is preserved separately. No tests ran in that attempt, and it is not counted as
product RED evidence. Only the two factory qualifications changed before the
clean original run; the assertions did not change.

Before sequentially reusing this worker's private completed build scratch,
all 56 prior body-validation product files were copied and hash-verified in
`lorvex-native-body-invariant-ffe07f-20261204/native-products-7227`.
The original source/log receipts and a product relocation receipt are retained.

## Limits

This change prevents new invalid metadata writes through these original
preparation paths. It does not migrate historical invalid rows. The current
database's retired CloudKit account/generation tables are not recreated for the
test; this is not personal account lifecycle acceptance.

Cloud `create_task` and `update_task` do not expose these metadata arguments,
reject unknown arguments before dispatch, and explicitly whitelist their
writes. No cloud tool schema change is needed for this fix.

The tests do not establish Apple UI/device, full-28 acceptance, a personal OAuth
connection, TestFlight distribution or production deployment. The combined
source requires its own exact helper build and focused affected validation.
