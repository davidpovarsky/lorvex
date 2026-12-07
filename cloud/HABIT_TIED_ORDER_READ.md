# Original native ordering for tied habit positions

`list_habits` already sorts distinct, explicitly represented manual positions. The remaining
case was a tie (including ordinary default position zero): the reader returned
the cloud row-change order instead of the original native habit catalog order.

## Authority and scope

The original `SwiftLorvexCoreService.loadHabitsSnapshot` selects active habits with:

```sql
SELECT ... FROM habits WHERE archived = ?
ORDER BY position ASC, name COLLATE NOCASE ASC, id ASC
```

The original `ApplyHabit` path validates cadence and names, applies Unicode hygiene,
derives lookup keys and resolves identity collisions. Applying the SQL directly
to raw cloud JSON, using a JavaScript locale comparator, or allowing only
selected alphabets would not reproduce that behavior.

The additive process action `read_habit_order` acknowledges
`habit_order_read_v1`. It receives only the captured active habit envelopes, a
canonical date and the existing bounded process identity. It accepts no task,
completion, preference, projected task scope, observed clock, timezone or
mutation request. The existing process byte/count/timeout bounds still apply.

`Bootstrap.store()` opens the original in-memory store using unchanged schema
and migrations. The original registry and `Apply.applyEnvelope` materialize each
habit. The original SQL then returns IDs only. Every active ID and materialized
version must equal the captured set, and no outbox row may have been authored.
The response cannot contain replacement payloads, authored clocks or envelopes.

A merge, remap, repair, changed membership or changed version returns the explicit
`reconciliation_required` deferral and rolls back the disposable materialization.
This read does not perform or publish a cloud repair. Invalid envelopes/payloads
and original forward-compatibility/operational-clock deferrals retain their
typed reasons. Database, missing-resource and subprocess failures propagate.

## Public read behavior

The cloud adapter binds each active row to its exact captured version and
serialized payload before sending its real schema/device fields to the helper.
It requires the response's exact contract, date, status and membership before
reordering the captured raw objects. The helper internally verifies the same
captured versions against original stored rows before acknowledging an order.

The public response still contains `date`, raw habit fields and the existing
per-date completion result. Unicode normalization affects native ordering; it
does not rewrite authored cloud names, notes or other fields. No persistent
row, HLC, audit, receipt, SQLite sequence or user data is changed.

Distinct explicit positions retain the existing synchronous fast path.
Unsupported schemas, lossy/noncanonical encodings and missing/non-numeric/unsafe positions keep
their existing compatibility behavior. Typed native refusal/reconciliation also
retains the captured catalog; this is explicit compatibility handling, not a
claim that an uncommitted merge has achieved native catalog parity.

A tied, eligible catalog now needs the current native helper. A missing,
mispaired or broken helper is an error; the adapter must not silently turn a
process failure into an apparently successful legacy order.

## Qualification

The ordinary-HTTP regression contains ten scripts/name styles, mixed supported
schemas, a rename, completion dates, archived membership and foreign accounts.
The corrected fixture is byte-identical between a Git-blob-verified archive of
the unmodified 0da060909e0fd7800faaf216bdc9d1f5eb54be77 runtime and the candidate.
It produces three failures and one passing future/noncanonical compatibility
control on the former, and four passes on the latter.

The first fixture contained an invalid negative manual position; the first
Swift fixture omitted four nullable-but-required payload keys. Their real failed
outputs remain retained. Only fixture construction was corrected to the original
schema006 (positions 0/0/-5 became 5/5/0; color, cue, day_of_month and
milestone_target are explicit null). All assertions and original validators
remain unchanged. The earlier incomplete-fixture runs are not native acceptance.

Focused native tests exercise original Unicode materialization, original
lookup-key collision reconciliation, rollback, invalid payloads, future-schema
and clock deferrals, identity/version fences, the real SQLite failure path and
the exact mutation-free response. Additional HTTP contracts verify raw authored
text, the explicit reconciliation reason, a real metadata interleaving, bounded
account reads and the immutable older helper's actual refusal after a successful
real start_task control. Negative transport tests execute the genuine helper
before corrupting its acknowledgment. Exact keys/date/contract/unique IDs and
membership fail closed; both public wrappers preserve the original process,
JSON and output-limit error mappings. The real unchanged 15000ms timeout remains
an explicit error.

The existing position suite retains all eight cases and every non-order
assertion. Its supported duplicate-position variant now expects the independent
original SQL order. The actual interleaving interceptor recognizes the two
additional selected metadata columns, so the same real SQLite write still runs;
no return value is replaced. The untouched suite's two superseded failures are
retained.

| Bound gate | Actual result | Raw log SHA-256 |
| --- | --- | --- |
| Corrected HTTP fixture on exact old runtime | 3 failed / 1 passed | b8e11059fdded86dbbc1a65d1c01e7ab293110cb880375c3a2dca6a1114072a6 |
| Identical corrected HTTP fixture on candidate | 4 passed | 2846d74ed8c967dbdd786c44a5eee0f7594806f124519e7f7fec1a5a5686bf58 |
| Original-store native read cases | 8 passed | 65cc5bb729435b112bf0a3d8fad41c64809b6b1091205940f25ae25ac5bcf38d |
| Actual helper/transport and existing position cases | 16 passed | 79c5cde4315586bf4def9ad0f42cb9cd8d960724ca671f81756a769139a10439 |

These gates bind product 3cec44d1b6f5720b9ca5732fdaf2e1a80765494e
and fixture follow-up 04b1bee05eb46d387ca902e0ad4ca79164c0f15a; the product
delta remains unchanged. The final 16-case receipt additionally records each
exact test hash. The current unstripped helper in those focused gates is
6cfcd960aa0beb6d4b26fbc7dd55b3f2be3d1b6bfca595a75c74e8586785a11f.
Evidence is retained under
/mnt/development/projects/gsd-lorvex-original-ui-20261206/lorvex-habit-tied-order-validation-c301f032.

## Completed Linux qualification

The original build.py --jobs 1 completed 110/110 XCTest cases (the prior 102 plus
eight new reader cases), including populated v8-to-v10 upgrade and both restored
backups. It packaged the actual x86_64 helper
020e5e385edb87a4a265c3fad576a8a1d35ca875804bb6f08b30623481f9360e and its original
resources. Its 355-input manifest is
2c00d286796e479ce41eda9044fd759e0422ea19c6626b80f8ee97acbcaf2e0a.
Only main.swift changed among the prior 354 inputs; NativeHabitOrderRead.swift
is the single added input. Original core, schema/migrations and payload contracts
are unchanged.

The complete canonical JavaScript verifier ran 399 cases: 398 passed, one
existing exact-SELECT interceptor failed to trigger its required SQLite write,
and none skipped. A one-line test-only correction to recognize the two new
selected columns then passed the entire affected eight-case active-catalog
file. The final canonical preflight verifies identical helper, resource and
runtime inputs; the other 391 case sources are unchanged. Thus all 399 cases
are covered by explicitly qualified evidence, not by a claimed fresh 399-pass
run. The original failure remains retained, and all nine historical-helper
compatibility cases passed in the complete run.

Static coverage is likewise explicit: 924 actual Linux cases, nine original
lifecycle cases rerun with the installed Swift compiler after an initial PATH
failure, and 17 actual historical Mac cases with their complete ten-file
dependency closure verified byte-identical. Those platform cases use real
ditto/xattr/xar and their original synthetic fixtures; none reads the changed
cloud helper or dispatcher. No replacement Apple executable was introduced.
The initial Linux platform errors and skipped xar case remain retained. The
unchanged original post-unittest static tier passed, including released
migration001–008 checksums, frozen payloadv1–v5, currentv6, 124 native tools and
30-language localization.

| Qualification receipt | SHA-256 |
| --- | --- |
| Complete native package raw log | 86f50d34d3e65f22047ba77202426b41c9444fef1d38c5ccc47cea256dc6bdb6 |
| First complete399 JavaScript raw log (398/1) | a972931c78d314674d19cd6dee9d0460bc53611427fe67bfc5e34a79c3f76060 |
| Corrected affected8 JavaScript raw log | 0e839d8922919602ede5a812682717fd814f17c3c00508f98d8ab7c7d682a7e7 |
| Composed source-qualified399 coverage | 01190eab1a6d0fe0b2017575f71a43b2c0473eafa7ff2120f405569c36678980 |
| Composed source-qualified950 static coverage | 4155c564e1a19f028870f4e70329f113ecaafc901b6df3e64af3f082c7cf6431 |
| Selected Mac17 complete input closure | 9014851d02aee153656fae1e1bd157a59eb67f44ab12e2f818349d11b463e1a3 |
| Original post-unittest static tier raw log | 64d8aea5352015bbad52324001ccf41bde870015f2f6c7cb3bd66746df596b16 |

These qualifications bind b6e918241f1f2f6b93abe1de54d50b270a0af048, whose only
delta from f4778c394291333100f68332f3077b9a97c1e037 is that one test interceptor.
The documented x86_64 artifact is not an ARM64 deployment artifact. Separate
ARM source/resource/native/HTTP qualification and current production
backup/restore gates are required before cutover.

Historical helper hashes and released schema/migration bytes remain unchanged.
A new current helper is a different artifact and must be source/resource
qualified by `verify-contracts.py` before use. Publication of these sources alone
does not establish qualification or authorize production deployment.
