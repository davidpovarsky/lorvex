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
