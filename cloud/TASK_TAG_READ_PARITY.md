# Original task tag ordering — isolated cloud candidate

This change corrects only the final `tags` projection of `get_task`, `list_tasks`, and `search_tasks`. It preserves the existing task filtering, pagination, raw fields, rich documents, dependencies, reminder projection and mutation receipts. The source-derived issue is recorded under Cloud05 child 1221276497188261.

## Original authority

`TaskResponse.loadEnrichedTaskJSON` and its bulk counterpart delegate tag order to `TaskEnrichment`: relationship `created_at` ascending, then the original tag `lookup_key` ascending. The existing public `TaskUpdateTags.findTaskTags` query uses the same SQL. The original Apply/tag repository owns Unicode hygiene, NFKC, default case folding and tag-identity convergence. The cloud wire payload has no authoritative `lookup_key`; JavaScript cannot recover that contract by sorting raw labels or using locale comparison.

The frozen observation `cloud/fixtures/task-tag-order-observation-v1.json` is produced by the original Bootstrap/Apply/TaskResponse/TaskEnrichment code against seven synthetic inputs. The original public deserializer maps missing or null tag arrays to an empty array. The first observation-harness ERROR is retained separately from the corrected original oracle PASS; it is not a product failure. Baseline REST/MCP actually produced four passes and four failures, including three independent ordering mismatches and the initial assertion of the state/restart case. A draft count classifier expected six failures; its ERROR and the actual raw TAP remain immutable, with a separate closed-result addendum.

## Captured read

The additive native command is `read_task_tags` with `task_tags_read_v1` and the explicit `captured_tasks` argument. One parameterized SQLite statement captures selected task roots, their actual list parents, only their task-tag edges, and the account tag catalog. The catalog is needed to let the original engine detect name collisions; unrelated task roots and edges do not enter this capture or its row bound. The existing 100,000-envelope / 32 MiB / 15-second process bounds remain unchanged. Empty task pages and empty tag relationships preserve the existing synchronous path without requiring a helper.

The helper materializes these captured envelopes in a fresh original store through Bootstrap, the original registry and Apply. It then checks exact identity/version membership and absence of repair output before calling the original public tag query. It returns only each requested task ID, its captured version, and the original ordered tag names. A merge, remap, repair or unresolved dependency produces explicit reconciliation-required evidence; it never invents a cloud ID mapping or commits a disposable repair. Schema/refusal categories are explicit. SQLite, resource and process failures propagate through the existing error boundary.

The adapter validates the exact response contract and keys, unique requested IDs, captured task versions, tag-array types and edge cardinality. It replaces only `tags` in the already captured result. The original task-result hydrator remains unchanged for raw mutation/receipt compatibility. `get_today`, `get_list_detail`, write-time tag handling, checklist/lateness parity and personal connector acceptance are outside this change.

## Qualified synthetic coverage

Original native package qualification on a64adcc5 completed 146/146 XCTest cases, zero failures or skips, with 359 original/materialized source inputs. The later SQL capture correction changes only JavaScript and its transport regression; native source and resource equivalence must be checked before reusing that helper. The old helper348 and prechange helper2be remain immutable and operational controls must demonstrate real refusal of the additive action.

The final JavaScript product source is `290fb7ffa4bd3d8d7cf83e6f025b2fbb72ca6ed3`. Two actual runs on that source completed on 8 December 2026: the 16 new HTTP/MCP/native transport cases and 95 existing affected cases all passed, with zero failures or skips. The new transport coverage includes real immutable348 control/refusal, 17 corrupt-response variants after a genuine helper response, the unchanged 15-second process boundary, and more than 100,000 unrelated valid task-edge rows. Existing coverage includes selected-page get/list/search, pagination/filtering, account boundaries, rich data, mutation receipts and replay. The read scopes and raw account clock/data fingerprints remained unchanged.

The first SQL capture candidate produced an additional real HTTP413 scalability failure on the unrelated-edge population. That receipt is retained before the SQL-scoping correction and subsequent GREEN. Neither the original oracle setup ERROR nor the overpredicted baseline-count ERROR is relabeled as a product failure or deleted.

The original full multi-version JavaScript gate remains a separate requirement. Its runner supplies the task-tag test's immutable348 role explicitly; it reuses the accepted current native package only after the complete 359-input manifest, package and dependency lock qualify. It does not rebuild a historical helper or change any historical expected hash. Source publication and the full gate's actual terminal result are recorded separately.

ARM64 packaging, populated production backup/restore, installation, personal connector behavior and Apple UI acceptance are not established by these Linux x86_64 synthetic results. No production deployment is authorized by this source candidate alone.
