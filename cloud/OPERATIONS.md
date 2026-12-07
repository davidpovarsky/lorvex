# Cloud task operations and retry contract

The cloud MCP catalog contains 28 tools, including `list_dependencies`,
`add_dependency`, `remove_dependency`, and `delete_task`. Task responses include
`depends_on`, an array of prerequisite task IDs. The original native host catalog
contains 124 unique tools. These catalogs serve their existing respective surfaces.

Dependency mutations run the existing Swift `TaskUpdate` preparation, mutation
and cycle validation. The helper emits the canonical task and edge outbox
payloads, including tombstones for removed edges. Canonical tombstones retain
the deleted row's historical snapshot version while their envelope contains the
new deletion version. The process adapter preserves this contract and rejects
future snapshots; upserts require matching payload and envelope versions.
An unknown, foreign, archived
or cancelled prerequisite is rejected by the account boundary or native domain
rules. Node does not implement a second dependency engine.

`delete_task` moves the task to Trash using the same `TaskArchive.archiveTaskOp`
as the app. It preserves the task and related data for recovery. It does not
invoke permanent deletion or bypass the canonical two-step Trash guard. Normal
list, search, dashboard and Today views exclude archived tasks; exact-ID reads
retain the rich archived object. Restore remains the app's existing canonical
restore operation, covered by the helper acceptance test.

Every write accepts `request_id`. Request IDs are scoped to the authenticated
account and bind the complete tool name and arguments with a canonical checksum.
Identical retries return the saved result; a different payload, tool, endpoint
pair or sync batch returns `idempotency_conflict`. A receipt from before this
change does not contain a checksum. Legacy sync receipts whose accepted results
carry immutable change sequence numbers are upgraded only after every submitted
wire envelope exactly matches those account-scoped historical changes. This
allows already committed outbox uploads to retry without another mutation.
Other unverifiable legacy receipts return HTTP 409
`idempotency_reconciliation_required`; the original receipt is retained. This
is distinct from a proven checksum mismatch (`idempotency_conflict`).

A client receiving reconciliation-required must pull the account's current
changes and acknowledge only outbox entries whose exact desired mutation is
already represented. Otherwise it must reconcile against current versions and
submit a new intent with a new request ID and correct CAS expectations. It must
not discard queued writes, silently repeat a possibly committed mutation, or
retry the same rejected ID forever. Compatibility acceptance must verify this
recovery in the native sync owner before deployment. Existing authorization
grants require no reconnection. Public successful sync response schemas remain
unchanged.

Ordinary writes, related entities, audit events and the final receipt commit in
one SQLite `BEGIN IMMEDIATE` transaction. Canonical Swift operations run on an
account-only snapshot; their envelopes, audit event and receipt commit in one
transaction after checking that the snapshot has not changed. Contention retries
are bounded, and any stale emitted entity rolls back the entire operation. The
complete returned task, including tags and dependencies, is frozen in its
receipt. Cloud audit entries remain durable and account scoped. The native
helper's `ai_changelog` is device local and never enters the sync stream.

The helper package links the existing native core sources and schema. They are
not modified. Deployment must ship the verified helper binary and its matching
resource bundles together with `tools.mjs`, `store.mjs`, `canonical.mjs`,
`request-fingerprint.mjs`, `sync-wire.mjs`, and `task-result.mjs`. Existing OAuth and old device
bridge URLs remain active. Back up and verify the cloud SQLite database before
replacing the service bundle.

## Acceptance commands

Build and test the real canonical helper with `python3 cloud/native/build.py --jobs 3`
(isolated scratch and cache paths are recommended on the shared runner). Run
`python3 cloud/verify-contracts.py` with the accepted current helper, its SHA-256,
the immutable original helper and a new evidence directory, as detailed in
[Contract acceptance](CONTRACT_ACCEPTANCE.md). The runner executes all existing
HTTP/OAuth/storage/account/receipt tests and rejects missing legacy fixtures and
skipped cases. A bare `node --test cloud/*.test.mjs` does not supply the required
multi-version artifacts. Then run
`node cloud/live-acceptance.mjs /path/to/new-receipt.json` from the repository
root. This last command uses a private temporary SQLite database, normal account
OAuth/PKCE and the packaged Swift executable, including dependency tombstones,
recoverable deletion, refresh/revocation and restart replay. It cleans up its
database and synthetic accounts. Receipts include source and binary hashes.

These cloud checks do not replace the native app regression suite, 124-tool MCP host acceptance,
physical-device synchronization or a live ChatGPT conversation. Their final
app-source evidence is owned by the native application lane.

Sync response capability negotiation and released174 compatibility are specified
in [Sync payload compatibility](SYNC_VERSION_COMPATIBILITY.md). Canonical storage
and cached receipts retain v6; projection is performed separately for each caller.
