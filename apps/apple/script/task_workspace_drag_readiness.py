"""Prepare the real iOS drag service before the unchanged native Board gate."""
from datetime import datetime, timezone
from pathlib import Path
import hashlib
import json
import re
import time
import uuid

SERVICE = "com.apple.DragUI.druid"
SERVICE_TARGET = "user/501/" + SERVICE
MAXIMUM_SECONDS = 30


def running_pid(text):
    """Require the exact installed service and its current running process."""
    if SERVICE_TARGET not in text:
        return None
    state = re.search(r"^\s*state = ([^\n]+)$", text, re.MULTILINE)
    pid = re.search(r"^\s*pid = (\d+)\s*$", text, re.MULTILINE)
    if not state or state.group(1).strip() != "running" or not pid:
        return None
    return int(pid.group(1))


def ready_listeners(events, pid):
    """Only original listener events from this daemon instance establish readiness."""
    found = {}
    for event in events:
        if (event.get("processID") != pid
                or not event.get("processImagePath", "").endswith(
                    "/DragUI.framework/Support/druid")
                or event.get("subsystem") != "com.apple.xpc"
                or event.get("category") != "connection"):
            continue
        message = event.get("eventMessage", "")
        for suffix in ("source", "destination"):
            marker = ("activating connection: mach=true listener=true peer=false name="
                      + SERVICE + "." + suffix)
            if message.endswith(marker):
                found[suffix] = event
    return found


def prepare(controller, key, simulator):
    """Warm only this run's fresh simulator; never change app data or replay a gesture."""
    c = controller
    uuid.UUID(simulator)
    matching = [item for item in c.receipt.get("cases", [])
                if item.get("key") == key and item.get("simulatorID") == simulator]
    assert len(matching) == 1 and matching[0].get("freshSimulator") is True
    record = matching[0]
    folder = c.out / key / "drag-service-readiness"
    folder.mkdir()
    started = time.monotonic()
    evidence = {
        "schemaVersion": 1, "sourceSHA": c.args.expected_sha,
        "simulatorID": simulator, "serviceTarget": SERVICE_TARGET,
        "helperSHA256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "startedUTC": datetime.now(timezone.utc).isoformat(),
        "maximumReadinessSeconds": MAXIMUM_SECONDS,
        "collectionMethod": "original-simulator-log-directory",
        "restartExistingService": False, "fixtureMutation": False,
        "countsAsTest": False, "queries": [], "result": "running",
    }
    record["dragServiceReadiness"] = evidence
    c.save()

    def remaining():
        value = MAXIMUM_SECONDS - (time.monotonic() - started)
        if value <= 0:
            raise RuntimeError("Native drag service readiness exceeded its 30-second bound.")
        return min(10, value)

    try:
        _, launch_log = c.run(
            key + "-drag-service-kickstart",
            ["xcrun", "simctl", "spawn", simulator, "launchctl",
             "kickstart", "-p", SERVICE_TARGET], timeout=remaining())
        match = re.fullmatch(r"\s*(\d+)\s*", launch_log.read_text())
        if not match:
            raise RuntimeError("Native drag service did not return an unambiguous PID.")
        pid = int(match.group(1))
        evidence["processID"] = pid
        # The service may already be running. Its exact PID's listener events
        # may precede this preflight, but cannot precede this freshly owned case.
        log_start = datetime.fromisoformat(record["startedUTC"]).strftime(
            "%Y-%m-%d %H:%M:%S%z")
        directory = (Path.home() / "Library/Developer/CoreSimulator/Devices"
                     / simulator / "data/var/db/diagnostics")
        predicate = (
            f"processID == {pid} AND subsystem == \"com.apple.xpc\""
            " AND category == \"connection\""
            " AND eventMessage CONTAINS \"listener=true\""
            f" AND eventMessage CONTAINS \"name={SERVICE}.\"")
        while True:
            number = len(evidence["queries"]) + 1
            code, path = c.run(
                key + f"-drag-service-listeners-{number}",
                ["/usr/bin/log", "show", "--directory", str(directory),
                 "--style", "json", "--start", log_start,
                 "--predicate", predicate, "--info", "--debug"],
                timeout=remaining(), check=False)
            query = {
                "path": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                "exitCode": code,
            }
            evidence["queries"].append(query)
            c.save()
            found = ready_listeners(json.loads(path.read_text()), pid) if code == 0 else {}
            if set(found) == {"source", "destination"}:
                _, state_log = c.run(
                    key + "-drag-service-current-instance",
                    ["xcrun", "simctl", "spawn", simulator, "launchctl",
                     "print", SERVICE_TARGET], timeout=remaining())
                if running_pid(state_log.read_text()) != pid:
                    raise RuntimeError("Native drag service changed instance during readiness.")
                evidence.update(
                    result="passed", listenerEvents=found,
                    currentInstanceLog={"path": str(state_log),
                        "sha256": hashlib.sha256(state_log.read_bytes()).hexdigest()},
                )
                break
            time.sleep(min(0.25, remaining()))
    except BaseException as error:
        evidence.update(result="failed", error=str(error))
        raise
    finally:
        evidence["elapsedSeconds"] = round(time.monotonic() - started, 3)
        evidence["finishedUTC"] = datetime.now(timezone.utc).isoformat()
        receipt = folder / "receipt.json"
        receipt.write_text(json.dumps(evidence, indent=2) + "\n")
        record["dragServiceReadinessReceipt"] = {
            "path": str(receipt), "sha256": hashlib.sha256(receipt.read_bytes()).hexdigest(),
        }
        c.save()
