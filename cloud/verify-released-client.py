#!/usr/bin/env python3
"""Prove HTTP compatibility with the exact released174 Swift core."""
import argparse
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

RELEASED_SOURCE = "3d87d0a59c7666ed87c8b47d233fd918e961726e"
PROBES = ["Released174HTTPCompatibilityTests.swift", "Released174DurableSyncTests.swift"]
ROOTS = ["apps/apple/core/Sources", "schema", "cloud/native/Sources"]
PACKAGE_FILES = ["cloud/native/Package.swift", "cloud/native/Package.resolved"]


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()


def source_manifest(root):
    files = {}
    for relative in ROOTS:
        for path in sorted((root / relative).rglob("*")):
            if path.is_file():
                require(path.resolve().is_relative_to(root), "Source link escapes frozen worktree")
                files[str(path.relative_to(root))] = sha(path)
    for relative in PACKAGE_FILES:
        files[relative] = sha(root / relative)
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--released-source", type=Path, required=True)
    parser.add_argument("--scratch-path", type=Path, required=True)
    parser.add_argument("--cache-path", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--current-helper", type=Path, required=True)
    parser.add_argument("--current-helper-sha256", required=True)
    parser.add_argument("--swift", default=shutil.which("swift"))
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parent.parent
    support = repo / "cloud/test-support/released174-http"
    released = args.released_source.resolve(strict=True)
    require(args.swift and Path(args.swift).is_file(), "An actual Swift toolchain is required")
    require(1 <= args.jobs <= 4, "Use one to four build jobs on the shared runner")
    require(git(released, "rev-parse", "HEAD") == RELEASED_SOURCE,
            "The legacy source must be the exact released174 commit")
    require(not git(released, "diff", "HEAD", "--", *ROOTS, *PACKAGE_FILES),
            "Released product code, package definition or lock has changed")
    untracked = git(released, "ls-files", "--others", "--exclude-standard", "--",
                    *ROOTS, *PACKAGE_FILES)
    require(not untracked, "Untracked production inputs invalidate frozen-source proof")
    before = source_manifest(released)
    # This imports the existing qualification authority, not a second validator.
    spec = importlib.util.spec_from_file_location("cloud_contract_qualification",
        repo / "cloud/verify-contracts.py")
    qualification = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(qualification)
    current_helper = args.current_helper.resolve(strict=True)
    current = qualification.qualify_current(repo, current_helper, args.current_helper_sha256)
    qualification.qualify_resources(current_helper)
    evidence = args.evidence.resolve()
    evidence.mkdir(parents=True, exist_ok=False)
    probe_hashes = {}
    for name in PROBES:
        origin = support / name
        destination = released / "cloud/native/Tests/LorvexCloudNativeTests" / name
        require(not destination.exists() or destination.read_bytes() == origin.read_bytes(),
                "Existing legacy probe differs; preserve it and use a fresh worktree")
        if not destination.exists():
            shutil.copyfile(origin, destination)
        probe_hashes[name] = sha(origin)
    common = ["--package-path", str(released / "cloud/native"), "-c", "release",
              "-j", str(args.jobs), "--scratch-path", str(args.scratch_path.resolve()),
              "--cache-path", str(args.cache_path.resolve())]
    env = {key: value for key, value in os.environ.items() if not key.startswith("LORVEX_")}
    # Compile with the same production import mode as the original native runner.
    # This step intentionally executes no tests; the HTTP driver below requires
    # one actual XCTest execution for each of its five subprocess invocations.
    build = [args.swift, "test", *common, "--disable-testable-imports",
             "--filter", "^__released174_compile_only__$"]
    with (evidence / "probe-build.log").open("w") as output:
        result = subprocess.run(build, env=env, stdout=output, stderr=subprocess.STDOUT)
    require(result.returncode == 0, "Released-source probe build failed; see probe-build.log")
    products = Path(subprocess.check_output(
        [args.swift, "build", *common, "--show-bin-path"], env=env, text=True).strip())
    artifacts = {}
    for path in products.iterdir():
        if path.is_file() and ("Tests" in path.name or path.name == "lorvex-cloud-native") and (
                path.suffix in [".so", ".xctest"] or os.access(path, os.X_OK)):
            artifacts[str(path)] = sha(path)
    require(any("Tests" in name for name in artifacts), "No compiled original-core test product")
    for path in products.rglob("*"):
        if not path.is_file():
            continue
        name = str(path.relative_to(products))
        canonical = None
        if "/Migrations/" in name:
            canonical = released / "schema/migrations" / name.split("/Migrations/", 1)[1]
        elif "/SyncPayloadContracts/" in name:
            canonical = released / "schema/sync_payload" / name.split("/SyncPayloadContracts/", 1)[1]
        elif name.endswith("/schema.sql"):
            canonical = released / "schema/schema.sql"
        if canonical:
            require(sha(path) == sha(canonical), "Frozen packaged schema differs: " + name)
    command = [args.swift, "test", *common, "--disable-testable-imports", "--skip-build"]
    env.update({
        "LORVEX_RELEASED_EVIDENCE": str(evidence),
        "LORVEX_RELEASED_SOURCE": str(released),
        "LORVEX_RELEASED_SWIFT_COMMAND": json.dumps(command),
        "LORVEX_RELEASED_PROBE_ARTIFACTS": json.dumps(artifacts),
        "LORVEX_CANONICAL_CORE_EXECUTABLE": str(current_helper),
        "LORVEX_RELEASED_CURRENT_SHA256": args.current_helper_sha256,
    })
    script_hashes = {path.name: sha(path) for path in support.iterdir() if path.is_file()}
    receipt = {
        "started": datetime.now(timezone.utc).isoformat(),
        "source_revision": git(repo, "rev-parse", "HEAD"),
        "released_source": RELEASED_SOURCE, "released_input_sha256": before,
        "probe_sha256": probe_hashes, "acceptance_script_sha256": script_hashes,
        "current_helper": current, "probe_artifacts": artifacts,
        "runner_sha256": sha(Path(__file__)),
    }
    (evidence / "preflight.json").write_text(json.dumps(receipt, indent=2) + "\n")
    with (evidence / "acceptance.tap").open("w") as output:
        result = subprocess.run(["node", "--test", "--test-reporter=tap",
            str(support / "acceptance.mjs")], cwd=repo, env=env,
            stdout=output, stderr=subprocess.STDOUT, timeout=140)
    receipt.update({
        "finished": datetime.now(timezone.utc).isoformat(), "exit": result.returncode,
        "tap_sha256": sha(evidence / "acceptance.tap"),
        "frozen_sources_unchanged": source_manifest(released) == before,
        "probe_artifacts_unchanged": all(sha(Path(name)) == value for name, value in artifacts.items()),
    })
    text = (evidence / "acceptance.tap").read_text()
    receipt["accepted"] = bool(result.returncode == 0 and
        re.search(r"^# tests 1$", text, re.M) and re.search(r"^# pass 1$", text, re.M)
        and re.search(r"^# skipped 0$", text, re.M)
        and receipt["frozen_sources_unchanged"] and receipt["probe_artifacts_unchanged"])
    (evidence / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print(json.dumps({key: receipt[key] for key in ["source_revision", "released_source",
          "exit", "accepted", "frozen_sources_unchanged", "probe_artifacts_unchanged", "tap_sha256"]}))
    require(receipt["accepted"], "Released174 HTTP compatibility acceptance failed")


if __name__ == "__main__":
    main()
