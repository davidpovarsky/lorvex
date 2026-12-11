# Qualified cloud contract acceptance

The cloud test suite deliberately uses two different native executables. The
current source-built helper exercises the installed behavior. The immutable
original task-only helper exercises older-client ingestion and genuine refusals
of commands it does not implement. Substituting the current binary for both roles
invalidates those compatibility checks.

## Reproducible command

Build and test the current helper with the existing `cloud/native/build.py`, or
reuse its accepted artifact when the source manifest and dependency lock still
match. Keep its Swift bundles adjacent. Then run:

```sh
python3 cloud/verify-contracts.py \
  --current-helper /absolute/current-bundle/lorvex-cloud-native \
  --current-helper-sha256 ACCEPTED_CURRENT_ARTIFACT_SHA256 \
  --original-helper /absolute/original-bundle/lorvex-cloud-native \
  --event-904-helper /absolute/preserved-904-bundle/lorvex-cloud-native \
  --event-784-helper /absolute/preserved-784-bundle/lorvex-cloud-native \
  --evidence /absolute/new-evidence-directory
```

The default scope runs every existing cloud test file. It rejects missing or
mispaired artifacts before dispatch, reconstructs the historical Node fixtures
from pinned Git objects, supplies every required helper/baseline variable, and
requires zero failures, cancellations or skipped tests. Evidence directories must
be new; earlier results are never overwritten.

The historical binary must have SHA-256
`348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8`.
Its original packaged copy is retained in the project evidence archive as
`lorvex-cloud-combined-ffe07f-20261204/artifacts-combined/`. Restore that exact
artifact and its bundles if unavailable; do not rebuild it and edit the expected
hash to match the rebuilt binary. A newly compiled helper belongs only in the
current-helper role, after its own acceptance.

The runner verifies every input in the current native source manifest, requires
the complete current input set and unchanged native package definition/lock,
checks packaged schema resources, and records source, artifact and baseline
hashes. It clears inherited `LORVEX_*` configuration before supplying the local
test configuration. The existing 15-second native command limit and all test
assertions remain unchanged.

## Explicit roles and historical source

| Test role | Artifact or source |
| --- | --- |
| Canonical task, habit, civil-date and briefing success | Accepted current helper |
| Briefing unsupported-command refusal | Immutable original helper |
| Planned-time historical payload ingestion | Immutable original helper |
| Old task helper refusing both habit commands | Immutable original helper |
| Original public habit receipt reader/writer | Git `2bede6eb1f33414a69faba7534f4d67f1d8cd04d` |
| Original task snapshot selector | Exact five-module closure from Git `f885409e6002d260cbb2ae3f3036d4680a092148` |

The projection baseline was originally recorded under local commit
`55cd5ef078accf5415042692ef394010c4286f13`, which is not available in the current
remote. The reachable integration parent `f885409e` has the exact same
`canonical.mjs`, `store.mjs`, `payload.mjs`, `task-result.mjs` and
`request-fingerprint.mjs` bytes as the preserved original acceptance receipt.
Only this complete selector dependency closure is used. Its unrelated
`tools.mjs` differs and is deliberately not represented as the original
55cd source. The original selector SHA-256 remains
`5d2860fed9170af6aa83f82189d3dfc0a2529145599ba7df3aa0ffd915761fce`.

The current habit HTTP mode is explicitly `projected`. It runs the original
assertions that the independent task alone is omitted, every retained wire row
and ordered HLC clock remains exact, and protected account/task state survives.
The tests retain their separate original full-snapshot mode for historical
comparisons; the runner does not silently accept either shape.

## Focused recovery and evidence reuse

`--scope legacy` selects the nine existing historical compatibility cases. It
requires all nine exact case identities to pass. `--scope projected-habits`
selects the original nine actual-native HTTP cases in projected mode. Both
scopes remain focused checks, not claims that the entire suite ran.

`--scope rolling-restore` runs the local HTTP/SQLite rolling-version probe with
real outputs from both native generations. It requires exactly one passing case
and no skips. It retains a populated compressed backup and helper input/output
traces whenever an evidence directory is supplied.

`--preflight-only` verifies artifact/source qualification and prepares fixtures
without executing tests. Its output is explicitly marked PREFLIGHT_ONLY.

On 7 December 2026, the earlier source `3757fbd3` had 371 passing JavaScript
cases, two setup failures and seven skipped historical cases. One failure used
the current binary where the immutable original was required; the other omitted
the old-briefing-helper path. The skipped cases lacked the original Node
baseline or original helper. No product assertion or expected hash was changed.

At integrated app source `a90bee9edccbc9abbb6e43ff1ea2244a9edde1b8`:

- The nine missing/failed historical cases passed: 9 passed, 0 failed, 0 skipped.
- The nine actual-native projected HTTP cases passed: 9 passed, 0 failed,
  0 skipped, including durable reopen, concurrent requests, duplicate replay,
  account isolation, metadata preservation and exact projected input.
- All 354 current native manifest inputs and the dependency lock matched the
  accepted `3757fbd3` helper. The only product differences between those source
  commits were two mobile UI files, outside cloud/native/schema inputs.
- The earlier 371 JavaScript passes and 101 native tests can therefore be
  retained for those unchanged inputs. The 380-case cloud acceptance set is
  covered by source-equivalent receipts, rather than represented as one new
  380-case invocation.

The raw focused results are retained under
`lorvex-upstream-validation/legacy-contracts-c301f032-run2/` and
`lorvex-upstream-validation/projected-habits-c301f032/`. The original failed
run is preserved alongside them. The exact source/equivalence receipt records
all relevant hashes and the distinct scopes.

These checks use the real x86_64 Swift executable and synthetic local HTTP/SQLite
accounts. They do not qualify an ARM64 production executable, deploy a service,
migrate a production database, sign in a personal account or establish Apple
device/TestFlight acceptance. Those gates remain separately owned.


## Rolling v5/v6 and populated restore

The rolling probe starts with an actual v5 HTTP task and rich document, retains
that offline snapshot, and adds v6 recurrence release history on the server.
The immutable original helper emits a v5 lifecycle outbox from the retained
snapshot. Its delayed HTTP sync push must preserve the server's complete v6
history and exact rich bytes. The current helper then consumes the actual
v6 HTTP snapshot, emits a v6 pause operation, and both request receipts replay
without duplicate writes or rewinding the newer state. Another account holds
the same task ID throughout and must remain unchanged.

The production backup script runs while the populated fixture WAL and connection
are open. After decompressing into a separate database, the test compares every
table's row count and the complete SQL logical digest, then starts a fresh HTTP
server. Preserved sessions, both native sync receipts, the original create
receipt, v6 history, rich bytes and account isolation are verified again.

The immutable **server helper** has an explicit maximum-schema gate at historical
`674b7e2c` in `NativeExecutor.execute`. It intentionally refuses a v6 snapshot.
An initial probe wrongly assumed that adapter would execute v6 directly; its
failed trace is preserved as `rolling-restore-c301f032-run1/`. The qualified
scenario retains that real refusal as a zero-mutation assertion and uses a
genuine pre-upgrade v5 outbox for the rolling write. It does not modify the
original binary, remove unknown fields, lower an envelope's schema version or
claim to test the old Apple app's forward-schema hydration. A current helper
must be deployed before a server account can contain v6 data.

The completed focused run is recorded in
`cloud/validation/20261207-rolling-native-restore.json`: 1 passed, 0 failed,
0 skipped. Its original v5 output and current v6 output are separate real helper
transcripts. This adds one new case to the 380-case source-equivalent acceptance
set; it is not represented as a newly executed full suite.


## Populated native v8 to v10 migration

`PopulatedMigrationUpgradeTests` uses the production `LorvexStore.open` path and
GRDB's original SQLite backup API. It creates a database through released
migration008, seeds a real immutable-helper v5 outbox plus task/reminder rich
bytes and a sync checkpoint, and takes an online backup. It then reopens the
same file with009/010 and requires no quarantine/reset, exact old data in every
existing table/column, unchanged original migration identities and checksums,
and the unchanged payload005 file. The restored v8 backup must upgrade to the
same complete database state.

The test adds recurrence release history and a local restore-progress receipt
to the upgraded schema, takes a second online backup, and verifies both ordinary
reopen and restore preserve every new and old row. Its focused invocation is:

```sh
LORVEX_MIGRATION_EVIDENCE=/absolute/new-evidence-directory \
  swift test --package-path cloud/native -c release --jobs 1 \
  --disable-testable-imports \
  --filter PopulatedMigrationUpgradeTests/testPopulatedVersionEightUpgradeAndBothBackupRestoresPreserveAllRows
```

Use the existing cache's owner, or an isolated scratch path. Do not change
permissions or delete another process's SwiftPM lock to reuse a cache. The
initial uid mismatch stopped before compilation and is retained as a separate
infrastructure result. The accepted x86_64 invocation ran one test with zero
failures; the existing101-test product acceptance remains separate. Receipt:
`cloud/validation/20261207-native-upgrade.json`. The released-byte audit is
`cloud/validation/20261207-migration-freeze.json`.

## Accepted ARM package and immutable evidence (7 December 2026)

The scoped cloud branch at `05a4ade885ca3fc9e890b25b7a976388f97adf50`
is integrated into `4a5c43776dbc2ce9b1a76c7a1cf3a4879b3cbd64`.
The 354 native product inputs, package manifest and lock are identical.
Only generated Hanlin source revision metadata differs; shipped SDK asset bytes
are identical. This qualification does not rename the original test executions.

The original ARM packaging program completed 101 XCTest methods with zero
failures. The added populated v8-to-v10 upgrade/restore case subsequently passed
once on x86 and once on ARM, using original LorvexStore.open and original
SQLite backup. These are separate runs, not one new 102-method gate. The ARM
real-helper HTTP projection mode passed 9/9; the same actual HTTP v6 request
produced byte-identical x86 and ARM output.

Managed encrypted immutable put/get, independent extraction, per-file hashes
and mode checks completed at 2026-12-07 14:36:51 UTC. The preserved cloud bundle
contains the exact original and current x86 helpers, fixture provenance,
sources, focused acceptance and upgrade/restore backups. The ARM bundle
contains exact source, its original 101-method packaging run, HTTP9, the
additional upgrade1, parity, native products and synthetic backups.

The two archive identities and the combined restore receipt are recorded in
`validation/20261207-archive-and-arm-acceptance.json`. The first upload attempt
failed because the Drive project exceeded its per-minute quota; that failure
is retained. The bounded later attempt succeeded with the existing configured
archive route. No credentials, archive configuration or source permissions were
changed, and no original artifacts were deleted.

The additional original full-snapshot timing qualification is documented in
`JSON_PARSE_PERFORMANCE.md` and
`validation/20261207-upstream219-full-snapshot.json`. ARM passed all six scoped
observations, while the x86 10k deadline failure remains open. This does not
close broad QL12, production deployment, personal OAuth or physical-device
synchronization acceptance.


## Released174 compatibility archive and native header gate

The real released174 read/edit/outbox retry/process restart proof is documented
in `SYNC_VERSION_COMPATIBILITY.md`. Its source/probes at `6ef0ab55`, all
original RED/GREEN and durable receipts, exact original/current helpers and
the full 387-case qualified output were sealed as one 503-file bundle. Managed
encrypted immutable put/get and actual extraction verified every file's hash,
size and mode on 7 December 2026 at 15:47:53 UTC. The first per-minute-quota
failure remains recorded; the bounded retry succeeded. Original evidence and
source files remain intact.

The separate Apple validation owner subsequently completed 21 native methods:
11 cloud-account sync cases and 10 idempotency recovery cases at
`1e151502035b423d12be0038fa6fa51bd38e6e2c`. These execute the real transport's
capability6 assertions and original SQLite retry/restart/account operations.
Current-protocol forwarding was repaired only in existing test fault adapters.
This Apple execution is a separate receipt, not part of the previously sealed
503-file bundle. Archive and native result identities are recorded in
`validation/20261207-released174-archive.json`.

The server runtime remains byte-identical to `80d97c16` through these test and
documentation changes. Deployment and final app acceptance remain with the
integration owner; the archive is not a deployment or distribution claim.


## Original macOS static cases

The native owner retained an actual full 950-method static execution with no
failures or skips at `ceeb112f43043ef05be526e2f2f8be8bf519f278`. This resolves
the platform-only remainder of the recorded Linux attempt: two quarantine
cases need xattr, fourteen notarization cases need ditto, and the original
installer identity case needs xar. The nine lifecycle methods whose Linux
setup lacked Swift on PATH had already passed separately with the installed
toolchain. The original failing Linux transcript is retained unchanged.

For these 17 macOS cases, every test and script input is byte-identical to
accepted runtime `0da060909e0fd7800faaf216bdc9d1f5eb54be77`. An independent Git
tree manifest confirms the entire script directory is unchanged except an
SDK attribution revision outside these inputs. Exact execution and equivalence
identities are in `validation/20261207-mac-static-equivalence.json`. No new
950-method execution is manufactured by combining runs, and this reuse makes
no claim about native UI behavior across SDK or host changes.

## Task tag read compatibility

The full runner binds `LORVEX_TASK_TAGS_OLD_NATIVE_EXECUTABLE` to the same exact immutable348 artifact as its other original-task compatibility roles. The test first executes an original supported task action, then requires the actual additive `read_task_tags` refusal. It never substitutes the current helper for that role. See [Original task tag ordering](TASK_TAG_READ_PARITY.md) for the original query, selected-root snapshot and preserved RED/GREEN evidence. The preserved904 and784 helpers remain separate required roles for the full calendar-event compatibility gate.
