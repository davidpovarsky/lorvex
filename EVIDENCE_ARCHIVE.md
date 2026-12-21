# Evidence archive

This repository holds product code, tests and real documentation only.
Agent evidence, validation captures, QA run outputs and logs are stored outside the code repository.

| | |
|---|---|
| Enforcement date | 2026-12-21 |
| Branch | `integration/lorvex-completion-ffe07f-20261204` |
| Parent commit | `8a59015e990d5d4cdf8e4ab8f0d9534d0554c5dd` |
| Files offloaded | 5 (23,790 bytes) |
| Server archive | `/mnt/development/projects/agent-evidence/repo-offload-20261221/lorvex/integration__lorvex-completion-ffe07f-20261204/deduplicated-in-repo-blob-index-and-git-parent` |
| Archive SHA256 | `-` |
| Manifest | `/mnt/development/projects/agent-evidence/repo-offload-20261221/lorvex/integration__lorvex-completion-ffe07f-20261204/MANIFEST.tsv` |

Restore any offloaded file: `git checkout 8a59015e990d5d4cdf8e4ab8f0d9534d0554c5dd -- <path>` (history is unchanged), or extract the archive.

Files referenced by code, scripts, CI workflows, Xcode/SPM/build manifests or agent instructions,
team docs (`ai-team`), license/provenance files, top-level guides and every path that exists in the
upstream project are kept in place.

New evidence and logs: write them to `/mnt/development/projects/agent-evidence/lorvex/<task>/` or to the
untracked `.reports/` folder of your worktree, and reference them from Asana by path and SHA256.
`.gitignore` and `.github/workflows/evidence-hygiene-guard.yml` (on both `pull_request` and `push`) enforce this.

See [`CODE_ATLAS.md`](CODE_ATLAS.md) and `.github/code-atlas/current/` for the live repository catalog.
