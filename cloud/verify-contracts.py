#!/usr/bin/env python3
"""Run cloud contracts with explicitly qualified current and historical helpers."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ORIGINAL_HELPER_SHA256 = "348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8"
EVENT_READ_HELPERS = {
    "904": ("LORVEX_EVENT_904_NATIVE_EXECUTABLE",
            "020e5e385edb87a4a265c3fad576a8a1d35ca875804bb6f08b30623481f9360e"),
    "784": ("LORVEX_EVENT_784_NATIVE_EXECUTABLE",
            "8bacfbc76a6b70dbfac1dc6bccd4d6ecf1815772fa716647f5b654b02a88d394"),
}
BASELINES = {
    "habit-receipts": {
        "revision": "2bede6eb1f33414a69faba7534f4d67f1d8cd04d",
        "anchors": {
            "cloud/canonical.mjs": "4205b63071294e0b42e370a40adf5e7ab52d14b2b664cc628ba9fd13540757e4",
            "cloud/tools.mjs": "2fdfb5832e4cdb6db4a924d17fefc2d9506083501d257485a044f546d7171829",
        },
    },
    "habit-projection": {
        # This selector and its five-module dependency closure match original 55cd5ef0.
        "modules": ["canonical.mjs", "store.mjs", "request-fingerprint.mjs", "task-result.mjs", "payload.mjs"],
        "revision": "f885409e6002d260cbb2ae3f3036d4680a092148",
        "historical_revision": "55cd5ef078accf5415042692ef394010c4286f13",
        "anchors": {
            "cloud/canonical.mjs": "5d2860fed9170af6aa83f82189d3dfc0a2529145599ba7df3aa0ffd915761fce",
        },
    },
}
LEGACY_CASES = [
    "Briefing transport: an explicitly mispaired old helper surfaces its real refusal",
    "the immutable original native core accepts the actual HTTP-cleared payload",
    "old actual habit receipt replays after deletion without date callback or available helper",
    "the original public reader can replay a newly committed habit receipt",
    "factoring preserves original task response and serialized receipt bytes",
    "HTTP replays actual pre-upgrade receipts after target deletion while the helper is absent",
    "HTTP legacy conflicts remain account scoped and do not fall through to an unkeyed write",
    "an unchanged original task helper accepts the account but refuses both new habit commands without fallback",
    "selection: every old task dispatch matches the unchanged original selector",
]
LEGACY_FILES = ["canonical-habit.test.mjs", "daily-briefing-read.test.mjs",
                "habit-native-http.test.mjs", "habit-snapshot-projection.test.mjs",
                "planned-time-contract.test.mjs"]

def digest(data):
    return hashlib.sha256(data).hexdigest()

def sha(path):
    return digest(path.read_bytes())

def utc():
    return datetime.now(timezone.utc).isoformat()

def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args])

def require(condition, message):
    if not condition:
        raise RuntimeError(message)

def snapshot(repo):
    names = git(repo, "ls-files", "-z", "--", "cloud", "schema").decode().split("\0")
    return {name: sha(repo / name) for name in sorted(names) if name and (repo / name).is_file()}

def qualify_resources(helper):
    manifest = json.loads((helper.parent / "source-manifest.json").read_text())
    expected = manifest["source_sha256"]
    resources = {}
    for path in sorted(helper.parent.rglob("*")):
        if not path.is_file() or path.parent == helper.parent:
            continue
        name = str(path.relative_to(helper.parent))
        value = sha(path)
        source = None
        if "/Migrations/" in name:
            source = "schema/migrations/" + name.split("/Migrations/", 1)[1]
        elif "/SyncPayloadContracts/" in name:
            source = "schema/sync_payload/" + name.split("/SyncPayloadContracts/", 1)[1]
        elif name.endswith("/schema.sql"):
            source = "schema/schema.sql"
        if source:
            require(expected.get(source) == value, "Packaged native resource mismatch: " + name)
        resources[name] = value
    require(any(name.endswith("/schema.sql") for name in resources), "Native schema bundle is missing")
    require(any("/SyncPayloadContracts/" in name for name in resources), "Native payload contracts are missing")
    return resources

def qualify_current(repo, helper, expected):
    require(sha(helper) == expected, "Current helper does not match its accepted artifact SHA-256")
    manifest_path = helper.parent / "source-manifest.json"
    manifest = json.loads(manifest_path.read_text())
    inputs = manifest["source_sha256"]
    require(bool(inputs), "Current helper has no source input manifest")
    actual_inputs = {str(p.relative_to(repo)) for root in [repo / "apps/apple/core/Sources", repo / "schema", repo / "cloud/native/Sources"] for p in root.rglob("*") if p.is_file()}
    require(set(inputs) == actual_inputs, "Current helper source manifest is incomplete for this checkout")
    require(git(repo, "show", manifest["source_revision"] + ":cloud/native/Package.swift") ==
            (repo / "cloud/native/Package.swift").read_bytes(), "Current helper package definition changed")
    for relative, expected_hash in inputs.items():
        source = repo / relative
        require(source.is_file() and sha(source) == expected_hash,
                "Current helper source mismatch: " + relative)
    require(sha(repo / "cloud/native/Package.resolved") == manifest["package_resolved_sha256"],
            "Current helper dependency lock differs from the checkout")
    return {"path": str(helper), "sha256": expected, "manifest_sha256": sha(manifest_path),
            "manifest_revision": manifest["source_revision"], "source_input_count": len(inputs),
            "swift": manifest["swift"]}

def restore_baseline(repo, evidence, label, config):
    revision = config["revision"]
    target = evidence / "baselines" / label
    files = git(repo, "ls-tree", "-r", "--name-only", revision, "cloud", "schema").decode().splitlines()
    selected = [name for name in files if
        (name.startswith("cloud/") and "/" not in name[6:] and
         name.endswith(".mjs") and ".test." not in name and
         ("modules" not in config or name[6:] in config["modules"])) or
        (name.startswith("cloud/hanlin-sdk/") and "modules" not in config) or
        name.startswith("schema/sync_payload/")]
    require(bool(selected), "Historical Git baseline is unavailable: " + revision)
    hashes = {}
    for name in selected:
        data = git(repo, "show", revision + ":" + name)
        output = target / name
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(data)
        hashes[name] = digest(data)
    for name, expected in config["anchors"].items():
        require(hashes.get(name) == expected, "Historical baseline anchor mismatch: " + label + "/" + name)
    return {"path": str(target / "cloud"), "revision": revision,
            "historical_revision": config.get("historical_revision", revision), "sha256": hashes}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--current-helper", type=Path, required=True)
    parser.add_argument("--current-helper-sha256", required=True)
    parser.add_argument("--original-helper", type=Path, required=True)
    parser.add_argument("--event-904-helper", type=Path,
                        help="Exact preserved x86 904 helper; required for all/calendar-event")
    parser.add_argument("--event-784-helper", type=Path,
                        help="Exact preserved x86 784 helper; required for all/calendar-event")
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--scope", choices=("all", "legacy", "projected-habits", "rolling-restore", "calendar", "calendar-event"), default="all")
    parser.add_argument("--preflight-only", action="store_true")
    args = parser.parse_args()
    repo = Path(__file__).resolve().parent.parent
    evidence = args.evidence.resolve()
    original = args.original_helper.resolve(strict=True)
    helper = args.current_helper.resolve(strict=True)
    require(sha(original) == ORIGINAL_HELPER_SHA256,
            "Historical helper mismatch: restore the immutable original; do not substitute the current helper")
    require(helper != original, "Current and historical helper roles must be distinct")
    current = qualify_current(repo, helper, args.current_helper_sha256)
    current_resources = qualify_resources(helper)
    original_resources = qualify_resources(original)
    event_helpers = {}
    for label, (variable, expected_hash) in EVENT_READ_HELPERS.items():
        value = getattr(args, "event_" + label + "_helper")
        if value is None:
            require(args.scope not in ("all", "calendar-event"),
                    "--event-" + label + "-helper is required for " + args.scope +
                    "; restore the exact immutable helper, never substitute the current one")
            continue
        old_helper = value.resolve(strict=True)
        require(old_helper not in (helper, original),
                "Current/original/event helper roles must be distinct: " + label)
        require(sha(old_helper) == expected_hash,
                "Immutable event helper mismatch: " + label)
        event_helpers[label] = {"path": str(old_helper), "sha256": expected_hash,
                                "environment_variable": variable,
                                "resources": qualify_resources(old_helper)}
    evidence.mkdir(parents=True, exist_ok=False)
    baselines = {label: restore_baseline(repo, evidence, label, config)
                 for label, config in BASELINES.items()}
    env = {key: value for key, value in os.environ.items() if not key.startswith("LORVEX_")}
    env.update({
        "LORVEX_CANONICAL_CORE_EXECUTABLE": str(helper),
        "LORVEX_ROLLING_CURRENT_EXECUTABLE": str(helper),
        "LORVEX_ROLLING_CURRENT_SHA256": current["sha256"],
        "LORVEX_ROLLING_ORIGINAL_EXECUTABLE": str(original),
        "LORVEX_BRIEFING_TEST_EXECUTABLE": str(helper),
        "LORVEX_BRIEFING_OLD_EXECUTABLE": str(original),
        "LORVEX_PLANNED_TIME_NATIVE_EXECUTABLE": str(original),
        "LORVEX_CIVIL_DATE_NATIVE_EXECUTABLE": str(helper),
        "LORVEX_HABIT_OLD_NATIVE_EXECUTABLE": str(original),
        "LORVEX_CALENDAR_OLD_NATIVE_EXECUTABLE": str(original),
        "LORVEX_TASK_TAGS_OLD_NATIVE_EXECUTABLE": str(original),
        "LORVEX_CALENDAR_PARITY_FIXTURE": str(repo / "cloud/fixtures/calendar-public-parity-observation-v1.json"),
        "LORVEX_CALENDAR_PARITY_FIXTURE_SHA256": "f08d9ecaf147867dcb1f45d94d47b583074e0be1330adb8346533898ff92ee86",
        "LORVEX_HABIT_NATIVE_EXECUTABLE": str(helper),
        "LORVEX_HABIT_NATIVE_SHA256": current["sha256"],
        "LORVEX_HABIT_NATIVE_SNAPSHOT_MODE": "projected",
        "LORVEX_HABIT_PROJECTION_EXECUTABLE": str(helper),
        "LORVEX_HABIT_PROJECTION_SHA256": current["sha256"],
        "LORVEX_HABIT_LEGACY_CLOUD": baselines["habit-receipts"]["path"],
        "LORVEX_HABIT_PROJECTION_BASELINE_CLOUD": baselines["habit-projection"]["path"],
    })
    for entry in event_helpers.values():
        env[entry["environment_variable"]] = entry["path"]
    env["LORVEX_EVENT_LOOKUP_FIXTURE"] = str(repo / "cloud/fixtures/calendar-event-lookup-parity-observation-v1.json")
    env["LORVEX_EVENT_LOOKUP_FIXTURE_SHA256"] = "445e3c7acc23f2d4578751452d1106d0abe842ff2f5a17a5001a7d94a77312e4"
    for variable, directory in [
        ("LORVEX_ROLLING_EVIDENCE", "rolling-restore"),
        ("LORVEX_BRIEFING_TEST_EVIDENCE", "briefing"),
        ("LORVEX_PLANNED_TIME_EVIDENCE", "planned-time"),
        ("LORVEX_HABIT_EVIDENCE", "habit-old"),
        ("LORVEX_HABIT_NATIVE_EVIDENCE", "habit-native"),
        ("LORVEX_HABIT_PROJECTION_EVIDENCE", "habit-projection"),
    ]:
        destination = evidence / directory
        destination.mkdir()
        env[variable] = str(destination)
    command = ["node", "--test", "--test-reporter=tap", "--test-concurrency=1"]
    if args.scope == "legacy":
        command += ["--test-name-pattern=^(?:" + "|".join(re.escape(name) for name in LEGACY_CASES) + ")$"]
        command += ["cloud/" + name for name in LEGACY_FILES]
    elif args.scope == "projected-habits":
        command += ["--test-name-pattern=^actual native ", "cloud/habit-native-http.test.mjs"]
    elif args.scope == "rolling-restore":
        command += ["cloud/rolling-native-restore.test.mjs"]
    elif args.scope == "calendar-event":
        command += ["cloud/" + name for name in [
            "calendar-event-read-contract.test.mjs",
            "script/calendar-event-lookup-parity-observation.test.mjs",
            "calendar-create-title.test.mjs", "calendar-temporal-contract.test.mjs"]]
    elif args.scope == "calendar":
        command += ["cloud/" + name for name in [
            "calendar-create-title.test.mjs", "calendar-temporal-contract.test.mjs",
            "civil-date-contract.test.mjs", "calendar-timeline-read-contract.test.mjs",
            "script/calendar-timeline-parity-observation.test.mjs"]]
    else:
        command += sorted(str(path.relative_to(repo)) for path in (repo / "cloud").glob("*.test.mjs"))
        command += ["cloud/script/calendar-timeline-parity-observation.test.mjs",
                    "cloud/script/calendar-event-lookup-parity-observation.test.mjs"]
    before = snapshot(repo)
    receipt = {"started_at": utc(), "source_revision": git(repo, "rev-parse", "HEAD").decode().strip(),
               "runner_sha256": sha(Path(__file__)), "scope": args.scope, "command": command,
               "current_helper": current, "original_helper": {"path": str(original),
               "sha256": ORIGINAL_HELPER_SHA256}, "baselines": baselines,
               "current_resources": current_resources, "original_resources": original_resources,
               "calendar_event_older_helpers": event_helpers,
               "source_before": before, "node": subprocess.check_output(["node", "--version"], text=True).strip(),
               "native_manifest_equivalent_to_current_source": True,
               "environment": {key: value for key, value in env.items() if key.startswith("LORVEX_")}}
    (evidence / "preflight.json").write_text(json.dumps(receipt, indent=2) + "\n")
    if args.preflight_only:
        print(json.dumps({"status": "PREFLIGHT_ONLY", "evidence": str(evidence)}))
        return 0
    log_path = evidence / "contracts.tap"
    with log_path.open("w") as log:
        result = subprocess.run(command, cwd=repo, env=env, stdout=log, stderr=subprocess.STDOUT)
    tap = log_path.read_text()
    totals = {name: int(value) for name, value in re.findall(r"^# (tests|pass|fail|cancelled|skipped|todo) (\d+)$", tap, re.M)}
    unchanged = (snapshot(repo) == before and sha(helper) == current["sha256"] and
                 sha(original) == ORIGINAL_HELPER_SHA256 and
                 qualify_resources(helper) == current_resources and qualify_resources(original) == original_resources and
                 all(sha(Path(entry["path"])) == entry["sha256"] and
                     qualify_resources(Path(entry["path"])) == entry["resources"]
                     for entry in event_helpers.values()))
    selected = [name for name in LEGACY_CASES if re.search(r"^ok \d+ - " + re.escape(name) + r"$", tap, re.M)]
    accepted = result.returncode == 0 and unchanged and totals.get("fail") == 0 and totals.get("cancelled") == 0
    if args.scope == "legacy":
        accepted = accepted and len(selected) == len(LEGACY_CASES)
    elif args.scope == "projected-habits":
        accepted = accepted and totals.get("skipped") == 0 and totals.get("tests") == 9 and totals.get("pass") == 9
    elif args.scope == "rolling-restore":
        accepted = accepted and totals.get("skipped") == 0 and totals.get("tests") == 1 and totals.get("pass") == 1
    else:
        accepted = accepted and totals.get("skipped") == 0 and totals.get("tests", 0) > 0
    if args.scope in ("calendar-event", "all"):
        fixture = json.loads((repo / "cloud/fixtures/calendar-event-lookup-parity-observation-v1.json").read_text())
        required_event = ["original public get_event parity: " + row["name"] for row in fixture["fixtures"]]
        required_event += [
            "event lookup original x86 helper " + label +
            ": real supported control and genuine new-command refusal"
            for label in ("348", "904", "784")]
        accepted = accepted and all(re.search(r"^ok \d+ - " + re.escape(name) + r"$", tap, re.M)
                                    for name in required_event)
        if args.scope == "calendar-event":
            accepted = accepted and totals.get("tests") == 29 and totals.get("pass") == 29
    if args.scope in ("calendar", "all"):
        fixture = json.loads((repo / "cloud/fixtures/calendar-public-parity-observation-v1.json").read_text())
        required_calendar = ["original public list_events parity: " + row["name"] for row in fixture["fixtures"]]
        required_calendar += [
            "calendar timeline read: the exact immutable original helper performs its real control then refuses the new command",
            "calendar timeline read: original one-generation forward compatibility remains authoritative"]
        accepted = accepted and all(re.search(r"^ok \d+ - " + re.escape(name) + r"$", tap, re.M)
                                    for name in required_calendar)
    receipt.update({"finished_at": utc(), "exit": result.returncode, "accepted": accepted,
                    "totals": totals, "selected_legacy_cases_passed": selected,
                    "source_and_helpers_unchanged": unchanged, "log_sha256": sha(log_path)})
    (evidence / "result.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print(json.dumps({key: receipt[key] for key in ("source_revision", "scope", "exit", "accepted", "totals",
                                                      "source_and_helpers_unchanged", "log_sha256")}))
    return 0 if accepted else 1

if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError, subprocess.CalledProcessError, KeyError, ValueError) as error:
        print("Cloud contract qualification failed: " + str(error), file=sys.stderr)
        sys.exit(1)
