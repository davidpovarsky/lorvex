# Honor supported synced default lists during cloud task creation

## Correction and exact delivery boundary

When list_id is omitted, cloud create_task now reads the account's original
default_list_id preference. If both the preference and its target list use a
currently supported cloud payload schema (1 through SCHEMA_VERSION, currently
5), its logical string value selects that same-account readable list. Otherwise
the existing Inbox fallback remains.

Before this change, a valid supported preference synced from the app was ignored:
cloud/tools.mjs always assigned args.list_id ?? 'inbox'. Capturing a task through
ChatGPT could therefore choose a different list from the same ordinary capture
through Hanlin or native MCP.

This delivery changes only implicit list resolution and imports the existing
SCHEMA_VERSION constant. The public input schema, explicit list validation,
task serialization, rich content, transactions, fingerprints, receipts and HLC
minting remain unchanged. The cloud validator still rejects list_id:null and
an empty list_id with invalid_argument_list_id. Explicit Inbox and existing
custom list arguments keep their original behavior, regardless of preference.

## Original behavior and data authority

Both native entry points reach the original resolver:

- LorvexHanlinHost.swift create_task passes optional listId to core.createTask.
- SwiftLorvexCoreService+Tasks.swift maps the draft to TaskCreateInput and calls
  TaskCreate.createTask.
- Native MCP TaskCreateToolHandlers calls TaskMutationToolStore, then
  CoreBridgeClientTaskCreateUpdate.taskRecordSpec. The ordinary record arm in
  SwiftLorvexCoreService+TaskBatch reaches the same createTaskInTx.
- TaskCreatePrepared calls TaskClassification.resolveRequiredTaskListId before
  persistence. Explicit ID wins; otherwise the preference is read and its
  target must exist. An unset or dangling default falls back to inbox.

TaskClassification has no archived-list predicate. Native archive retains the
list and does not repoint the preference, so an archived supported default is
still selected. Native deletion repoints a deleted default to Inbox; fallback
also covers incomplete sync and deleted-preference ordering. Native managed
opens seed Inbox, and ordinary Inbox archive/delete are refused.

The sync identity is entity_type=preference, entity_id=default_list_id.
PayloadLoaders.preferenceUpsertPayload parses the native preferences.value
JSON-in-TEXT once and ships the logical JSON value. The cloud reads that string
once; it neither normalizes nor double-decodes it. Existing CloudStore.entity
handles supported-record decoding and account isolation. A metadata-only
account-scoped lookup prevents interpreting newer opaque preference/list
envelopes. Neither lookup writes or repairs data.

The lookup runs inside the original create transaction after existing argument
and date validation, before the single task write. An existing request receipt
returns before this lookup. Changing the preference cannot retarget a replay.

## Forward compatibility remains explicitly limited

The original native Capability rule is richer than the current cloud resolver:
versions through 5 parse fully, version 6 can parse known fields after strict
original validation, and versions 7+ are deferred to the pending inbox.
Apply.swift validates known payload fields before the version deferral;
ApplyMemory and ApplyList then impose their original domain rules.

CloudStore accepts and preserves newer envelope JSON opaquely. Its entity reader
is not an authoritative native materialization validator. The existing cloud
payload projector fills fields and checks required types/ranges; it does not
implement every original format or domain rule. This patch does not add a second
decoder or extend the native helper.

After peer review, the delivery was deliberately limited to the cloud's existing
supported versions. All >5 records keep the previous Inbox behavior for implicit
selection and remain byte-for-byte stored. Valid native schema-6 default-list
materialization is an OPEN capability gap. Native devices may also retain an
older materialized value under a deferred newer envelope; this resolver does
not reconstruct a device's historical materialization from cloud change history.

Current malformed rows remain governed by existing store/native validation.
This small resolver does not claim to validate arbitrary sync payloads. It also
does not change explicit-list validation or future-record ingestion policy.

## Actual evidence and preserved intermediate results

Base: 9c7df5714baada6fa2fe0abba7c5c5aec7413843, including the accepted Inbox
navigation repair. All local HTTP runs used Node v24.22.0, the original
createCloudServer on 127.0.0.1, fresh in-memory SQLite, and synthetic accounts.

| Phase | Product/test source | Actual result |
| --- | --- | --- |
| Original source RED | tools 22924569, original test 1a92609f | 8 tests: 4 failed, 4 passed; exit 1 |
| First candidate GREEN | tools b02f8e46, same test 1a92609f | 8/8 passed; exit 0 |
| First-candidate unchanged affected contracts/Inbox | tools b02f8e46 | 19/19 passed; exit 0 |
| Peer-discovered native future-parity check | tools b02f8e46, expanded test ab4e1362 | Native-compatible schema6 passed; schema7 preference and target both failed; 1 passed/2 failed |
| Separately named scoped cloud-policy RED | tools b02f8e46, final test 1555abfd | Supported schema1 passed; opaque schema6/7 preference and target controls failed; 1 passed/4 failed |
| Final scoped GREEN | tools 771359f7, same final test 1555abfd | All 13 passed, zero skipped; exit 0 |

The earlier schema6 success and schema7 failures are preserved with their exact
test source and raw log. They are not relabeled as failures of the newly chosen
cloud-only support policy. The 19 affected tests were run on the first candidate;
final correction acceptance uses the 13 directly affected tests and final source
gates. No additional broad runtime suite is claimed.

| Artifact | SHA256 |
| --- | --- |
| Original tools | 229245698cb3d9ae3dd5574612f621fb206ac8c92daa1756cb2b8da7739c9a7d |
| First candidate tools, preserved | b02f8e465c3927e9d1bcadbe2e58046de4fcc74b9e03969697569fb1c1b60d3f |
| Final cloud/tools.mjs | 771359f79d889da3c6f9004b80b6f26fa2ec3d6a8e999d3e05664a53c3526b79 |
| Final cloud/default-list.test.mjs | 1555abfd8ea10b28479c12aa0e0d6dc74556d934774e90db910dba1de68edf61 |
| Original RED log | 1cde1708d3c554c346b236bfae1873ed1f6345bb383dfc0a0f02e69a09b3d094 |
| First candidate GREEN log | 189576715fd3b44d99f54f5f1d3830d8042f557d7b63c61c40689244920a54ac |
| First candidate affected 19-test log | e25967996e52254b35cb38a51218f3c1b629853cda3f92dd8f1e0c944bcaa3b3 |
| Native future-parity RED log | 557c8917d4ce948a5662ab57c40557c665eeebb0abab72d4680d3a8c22e433a8 |
| Scoped cloud-policy RED log | 4ac09a0aa44ec96e5e96cb41e191f9f5edd6de544b8a2ed7b6eb82884b410b33 |
| Final 13-test GREEN log | 77fc0f21a8244c4b6c389e81adbab6938976a82f2cedd8bff09aa167ff4aaccd |

Preference/list fixtures enter through the authenticated v1/sync/push route.
Creates and replays enter through MCP tools/call. Checks cover:

- Supported custom defaults, archived defaults, explicit list/Inbox precedence,
  Hebrew/Arabic/CJK/emoji notes, and newly created rich-content byte preservation.
- Absent, Inbox, dangling, preference-tombstone and list-tombstone fallback,
  with no Inbox seed or repair write.
- Separate accounts, matching list IDs, and a target existing only in another
  account.
- Replay after a default change, a fresh request reading the new value, and
  unchanged request-conflict behavior.
- Null/opaque/nested preference values without double decoding.
- Existing explicit missing/foreign/empty/null errors without side effects.
- Supported schema1, plus independent opaque schema6/7 preference and list
  controls under the explicitly limited cloud policy.

For each successful create, tests compare every existing entity row, including
lists, preferences, existing tasks and other accounts; assert one task, one
change, one audit, one request receipt and one HLC tick; and preserve prior rows.
Replay/error controls compare every CloudStore table, sqlite_sequence,
total_changes() and in-memory clock state.

A fixture expectation was corrected from applied to the original sync endpoint's
actual accepted status before the first test launch. No failed test run is
attributed to that preparation correction. All later sources/logs are retained.

Evidence, exact commands, source manifests, policy decision and receipts:
  /mnt/development/projects/evidence/lorvex-default-list-ffe07f-20261204

No Swift/native-helper job, UI gate, live-account operation, production mutation
or release action was performed. Held Unicode-ingress work was not modified or
incorporated. Native schema6/historical-materialization parity and the wider
native/UI/TestFlight gates remain open.
