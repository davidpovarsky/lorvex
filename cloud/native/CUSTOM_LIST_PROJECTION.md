# Independent task components in custom lists

The snapshot selector can omit an independent plain task component when its
custom list is guaranteed to be materialized by the original native Apply
boundary. Every list envelope stays in that boundary. The original Swift
Apply, Workflow and Outbox engine, schema, payload contract and helper protocol
are unchanged.

## Parent proof

The production snapshot comes from the existing account-filtered transaction.
A custom parent is eligible only when its exact canonical lowercase UUID has
one envelope in that snapshot, with operation `upsert`, payload schema 5, and
matching payload/envelope identity and version. A second envelope permanently
disqualifies the identity for this selection pass. The canonical inbox retains
its original seeded-parent behavior.

The original `EntityKind.topologicalEntityOrder` places lists before tasks.
`NativeExecutor.hydrate` uses that ordering. `ApplyList.applyListUpsert` writes
the exact list identity, after original native validation; it does not merge
lists by name or mutate tasks. The canonical list schema has an identity
primary key and no unique-name constraint. Soft archive preserves the list row.

`ApplyFk.requiredDependencies` declares the named task list as a hard parent.
`ApplyTask.resolveListId` returns that exact identity when its row exists.
Missing parents and tombstoned lists can instead defer or fall back to the
inbox. Those task components remain in native hydration. Duplicate, deleted,
historical-schema and incoherent parent identities are also ineligible.
The original delete trigger rehomes only tasks naming the deleted list.

The app's `AbsencePreserveReemit` driver can detect divergent list fallback and
publish a convergence snapshot. The cloud helper hydrates through Apply
directly and does not run that app-level collection step. The recorded deleted
list case materializes fallback in the original helper and emits the acted-on
target. Exact full-versus-selected output is the acceptance oracle; the test
retains the original behavior instead of assuming every fallback emits a row.

## Existing safeguards

All previous omission conditions still apply: exact raw JSON round-trip,
well-formed scalar strings, original device byte cap, current schema and field
types, bounded plain text, coherent lifecycle fields and original clock checks.
The target, every hard or soft task reference, recurrence lineage, reserved
UUIDv8 task identities and required checklist collision barriers remain.
Every original envelope HLC is still sent in order, including repeated values.

A malformed list is retained for original native validation. This change adds
no list validator or alternate parser. Unknown entity kinds, future schemas,
redirects and unresolved task references keep their original full fallback.
Read/search/export paths and list mutation tools are unchanged.

## Correctness evidence

The pre-edit source proof independently bound twenty original source files.
The new custom-list tests cover ten functions and 45 distinct actual
full-versus-selected native pairs: UUIDv4/v7 and multilingual components,
all lifecycle actions, archived lists, deleted/missing/duplicate parents,
malformed and wire-ambiguous lists/tasks/children, retained graph references,
large and unusable clocks, and reserved recurrence identities. A real cloud
creation/lifecycle case also verifies foreign-account isolation, unchanged
unrelated bytes and receipt replay without another helper invocation.

The first focused run passed nine functions and failed a new fixture's extra
assumption that all unrelated fallback tasks must appear in the outbox. Its
full-versus-selected comparison already matched. The original helper and app
driver distinction above corrected that assumption; the affected function's
eight cases then passed. Both the original failure and source are preserved.
The existing 44 affected projection/gateway checks passed with no skips.

One separately recorded simultaneous-rejection case has an internal diagnostic
difference: a retained invalid list plus an omitted task with an operationally
unusable HLC produces `ApplyError` under full hydration and `NativeError` under
projection. Both exit with failure. Actual HTTP requests through each route
return identical `422 {"error":"canonical_transition_rejected"}` and leave all
nine SQLite tables unchanged, including entity/change/audit/receipt/account
state. Exact successful and comparable rejection assertions remain unchanged;
there is no universal internal stderr or error-class ordering guarantee.

The helper is the original merged-source Linux x86_64 binary with SHA-256
348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8.
All 334 native manifest hashes were verified unchanged before reuse. This
Node-only change required no new Swift build and conveys no Oracle ARM or
Apple runtime deployment claim.

## Frozen 10,000-task measurement

The fixture retains the original 10,000 task identities and raw payload
spelling, changing only `list_id` from inbox to one new canonical UUIDv4 list.
It retains the original unrelated tag and appends one original schema-005 list
envelope, for 10,002 envelopes. The frozen fixture file SHA-256 is
b83222b5acbf0fd570aa0df5624aa8deb3520c46c8f2a196809036512cf99f48;
the envelope-array SHA-256 is
bd5e67fc887eb20362633b6da33612d49afcdd5f91e80a0a72e4ce0315ebb526.

The original 15,000 ms process deadline is unchanged. One original baseline
operation transferred 14,280,066 bytes and timed out: helper elapsed 15,149 ms,
whole gateway operation 15,676 ms. All tables were unchanged, no receipt was
created, and the database reopened with equal logical hashes and valid
integrity/foreign keys. Timer scheduling and input/transport account for
elapsed time beyond the configured process deadline.

The candidate passed on the exact same frozen fixture and native helper:
994.633 ms for the gateway operation, including 336.589 ms in the native process.
It sent three required envelopes plus all 10,002 original HLC values, totaling
382,739 bytes. Protected entities and the foreign account stayed byte-equal;
receipt replay ran no helper, a foreign reference was rejected, and exactly one
receipt was committed. Reopening preserved complete logical table hashes,
with integrity and foreign-key checks passing. Baseline and candidate ran in
separately verified uncontended windows with one measured action each.

| Frozen custom-list account | Original selector | Candidate selector |
| --- | --- | --- |
| Envelopes transferred | 10,002 | 3 plus every original HLC |
| Input bytes | 14,280,066 | 382,739 |
| Helper result | Original 15-second timeout | Success in 336.589 ms |
| Gateway operation | Failed after 15,675.662 ms | Success in 994.633 ms |
| Receipt | None; all tables unchanged | One; replay invokes no helper |

The failed baseline is a censored timing, not a completed-operation speedup
ratio. Its original timeout and raw result remain preserved.

These are isolated synthetic measurements. Dense rich/recurring graphs,
missing/ambiguous parents, unusual wire encodings and other conservative
fallback cases remain outside this performance claim. Account scanning and
complete ordered HLC transfer remain proportional to account size. General
large-account acceptance and production/Apple qualification remain open.
