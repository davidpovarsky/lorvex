# CLAUDE.md — Lorvex

This repo holds the Apple-native Lorvex app and the schema, CloudKit, and
behavior-contract artifacts it owns. Read this first, then `apps/apple/CLAUDE.md`,
the app's operating manual. For open-ended work or a handoff, read
[Choosing the next change](ROADMAP.md#choosing-the-next-change) before picking an issue.

```
apps/apple/      Apple-native, pure Swift.        → apps/apple/CLAUDE.md
schema/          SQLite schema — the app's authority, plus sync payload manifests.
cloudkit/        CloudKit record-type template/reference.
spec/            Behavior contract (docs + fixtures).
docs/            Project-level docs.               → docs/INDEX.md
plugins/lorvex/  Claude Code plugin: MCP launcher + skills. → plugins/lorvex/README.md
.claude-plugin/  Claude Code marketplace listing for plugins/lorvex.
```

The former cross-platform Tauri/React/Rust implementation was removed from this
tree on 2026-09-17. This repository's history keeps its last in-tree state at
commit `00520f17` (`apps/tauri/`), the parent of the commit that removed it;
its full history lives in `github.com/boyugou/ai-native-todo`. It is historical
context only, never a dependency or a behavioral oracle.

## Hard rules

1. **Pure Swift, no FFI, no second implementation in-tree.** The app runs on the
   pure-Swift `LorvexAppleCore` package (`apps/apple/core`) behind
   `SwiftLorvexCoreService`. Never add a Rust or web runtime, an FFI bridge, or
   cross-platform shims.
2. **`schema/` is the schema authority.** `schema/schema.sql` is the version-1
   baseline and `schema/migrations/` the numbered ladder after it. The app
   realizes both byte-for-byte through its embedded copies
   (`apps/apple/Sources/LorvexCore/Resources/schema.sql` and `Migrations/`),
   governed by the embed check, migration ladder, and schema-freeze gate
   (`apps/apple/script/verify_schema_embed.sh`, `verify_migration_ladder.py`,
   `verify_schema_freeze.py`). The freeze is armed
   (`schema/migration_policy.json` has `launched: true`): a schema change is a
   new numbered migration in `schema/migrations/`, mirrored into the embedded
   copy, and `schema.sql` and released migrations are never edited. The sync
   wire's field inventory is versioned independently in `schema/sync_payload/`:
   changing a known entity or field requires an explicit `payloadSchemaVersion`
   bump and the next contiguous manifest; released manifests are immutable.
3. **Contact routes through the lorvex.app support/privacy pages.** No email
   addresses anywhere.

## Repository and privacy

This repository (`github.com/boyugou/lorvex`) is public and is the only
working repository: every tracked file is published when it is pushed.

- Never commit credentials, signing material, email addresses, a personal
  name in a signing identity, or a developer machine's paths. The static gate
  `apps/apple/script/verify_public_safety.py` rejects them; run
  `apps/apple/script/verify_static_gates.sh` before pushing.
- Local-only files (`secrets/`, `CLAUDE.local.md`, tool state, build and
  capture output) are listed in `.gitignore`; add any new kind there.
- Commit with a GitHub noreply address.
- Setting up a machine, the local files a clone lacks, and the release steps:
  `docs/development/NEW_MACHINE.md`. Open work: `ROADMAP.md`.

## Where things are

- **Apple app** (`apps/apple`): SwiftPM package, `swift build`/`swift test` from
  that directory. Its operating manual is `apps/apple/CLAUDE.md`.
- **Website** (`lorvex.app`): not on this branch. Its source is the orphan
  `site` branch, and the built pages are the `gh-pages` branch, which GitHub
  Pages serves. Work on it in a clone or a working tree of its own
  (`git worktree add ../lorvex-site site`); the README on that branch has the
  build, verify and publish commands. The two branches share no file with
  `main`, and no website file belongs on `main`.

## The Swift core

The Apple app's backend is the pure-Swift `LorvexAppleCore` package. Its
current shape is described in the Core section of
`apps/apple/docs/architecture/apple-native-architecture.md`; why it is pure
Swift, what stays shared as language-neutral artifacts, and how the port was
sequenced are recorded in `docs/decisions/pure-swift-core-port.md`. Status and
remaining schema-backed gaps are tracked in `ROADMAP.md`. Read both before
extending the core: the boundary decisions in the record still hold.

## Subagents

Assign one bounded objective per subagent; the controlling session owns
acceptance review. Do not pin a model or reasoning setting in repository policy.

<!-- itorah-hygiene-and-catalog-policy-20261221 -->
## Repository Cleanliness, Order & Cataloging Rules (Mandatory)

1. **Product Code, Tests & Real Docs Only (`EVIDENCE_ARCHIVE.md`):**
   - Never commit agent evidence, validation captures, QA run outputs, screenshots/videos, or logs into this repository (`evidence/`, `Evidence/`, `Verification/`, `artifacts/`, `reports/`, `docs/**/validation/`, `Documentation/Validation/`, `Documentation/QA/`, `*.log`, `*.stdout`, `*.stderr`, `*.ips`, `*.xcresult/` outside `Tests/`/`Fixtures/`/`testdata/`).
   - Store all evidence outside Git under `/mnt/development/projects/agent-evidence/lorvex/<task>/` or untracked `.reports/`, and cite exact path + `SHA-256` in Asana.
2. **Branch & Structural Order:**
   - Always branch from an up-to-date, cleaned branch that already contains `EVIDENCE_ARCHIVE.md`, `CODE_ATLAS.md`, and `.github/workflows/evidence-hygiene-guard.yml`. Never branch from stale pre-cleanup commits.
   - Never commit duplicate root files (`* (2).*` such as `CLAUDE (2).md`), stray root logs/archives, or new top-level case-sensitivity collisions (`Docs/` vs `docs/`, `Scripts/` vs `scripts/`, `Tools/` vs `tools/`).
   - Keep local worktrees minimal and clean up temporary worktrees after pushing.
3. **Code Cataloging (`CODE_ATLAS.md` & `.github/code-atlas/current/`):**
   - Consult [`CODE_ATLAS.md`](CODE_ATLAS.md) and the live branch catalog ([`MODULES.md`](.github/code-atlas/current/MODULES.md) · [`TREE.txt`](.github/code-atlas/current/TREE.txt) · [`paths.tsv`](.github/code-atlas/current/paths.tsv) · [`symbols.tsv`](.github/code-atlas/current/symbols.tsv)) BEFORE broad searches or structural edits to respect module ownership and Upstream/Downstream boundaries.
   - Refresh the catalog when adding major modules, targets, or long-lived branches (`/mnt/development/tooling/bin/enforce_repo_hygiene_atlas.py`).
4. **Automated Enforcement:**
   - `.gitignore` and [`.github/workflows/evidence-hygiene-guard.yml`](.github/workflows/evidence-hygiene-guard.yml) (running on both `pull_request` and `push`) enforce these rules. Never delete, weaken, or bypass them.
5. **Continuous Sync, Merge & Zero-Loss Rules:**
   - Commit and push scoped work to `origin` at every milestone and before ending any session or handoff; never leave unique code stranded only in local worktrees or `/tmp`.
   - Before starting work and before opening/updating a PR, run `git fetch origin` and merge the active canonical integration base (`git merge --no-edit origin/<base>`) so branches never drift.
   - Never delete a worktree unless `git status --porcelain` is clean AND exact `HEAD` SHA is verified on GitHub (otherwise preserve to `sync/<host>-preserve-<date>/<slug>`). Never force-push shared branches; merges to `main`/release and signing require explicit owner approval.
<!-- /itorah-hygiene-and-catalog-policy-20261221 -->
