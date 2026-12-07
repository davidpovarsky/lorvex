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

Full current-helper packaging and affected/legacy contract qualification follow
these focused gates; they are not inferred from them.

Historical helper hashes and released schema/migration bytes remain unchanged.
A new current helper is a different artifact and must be source/resource
qualified by `verify-contracts.py` before use. Publication of these sources alone
does not establish qualification or authorize production deployment.
