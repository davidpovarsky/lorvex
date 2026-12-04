# Locally authored task body validation

Native task creation and update now use the original
`ValidationText.validateBody` after their existing Unicode sanitizer.
This closes a mismatch where a local write could persist a whitespace-only
body and enqueue it, while the original receiving `ApplyTask` rejected the
same envelope as an invalid payload.

The change is limited to `TaskCreatePrepared` and
`TaskUpdatePreparation`. It preserves the original typed validation errors,
50,000 Unicode-scalar limit, 120,000 canonical-escaped-byte budget,
Unicode sanitization, and combined task-text/rich-document budget.
Unset, clear, exact empty and invisible-only values keep their existing
semantics. The receiving applier and schema are unchanged.

## Focused original-core proof

Run the existing Linux native package with the selected XCTest class:

```sh
swift test --package-path cloud/native -c release -j 2 \
  --disable-testable-imports --filter NativeOptionalBodyInvariantTests
```

The six test functions cover 25 create/update cases. They call the original
Workflow writers, original outbox generation and original native Apply path.
They include three whitespace classes for each writer; omitted, clear, empty,
invisible-only and multilingual text; original scalar/byte bounds and
overflows; and unchanged rich-document/component-state bytes.

Failed writes compare byte snapshots of every table in the current migrated
database, including the actual outbox, persisted versions, checkpoints and
physical database identity. The historical CloudKit account/generation
tables were deliberately removed by migration 002 and are not reintroduced
or claimed as tested.

On the unchanged original source, four control functions passed and two
functions failed with 24 expected assertions: all six bad writes were
accepted locally and rejected by original Apply as an empty body.
With the two validator calls changed, the exact same test source passed all
six functions with zero failures in 7.479 seconds.

- Final test SHA-256: `49c1b992eae765c65064eb25f2a482d8d5a978d5bb5933265139275dd14c0cc6`
- Original clean RED log: `53c9fd8fbcefce197fed156b1baf2de009cdcebce343cbe65fd6bea8c5a63d71`
- Candidate GREEN log: `a00dd01280d7f1b533be8514f45681b8f3323f731ac6d89d1011cc70ed67247b`

The raw logs and exact source/command receipts are retained in the project
evidence archive. An initial copied-cache path error and two corrected
fixture mistakes are retained separately and excluded from the clean
RED/GREEN result.

This proof covers the native core write invariant. It does not count as a
physical iPhone/iPad acceptance run, a production deployment, or a migration
of previously stored invalid bodies.
