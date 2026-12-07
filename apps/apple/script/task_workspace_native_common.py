"""Shared constants and evidence helpers for native workspace acceptance."""
from __future__ import annotations

import argparse
import datetime as dt
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import time
import uuid
import xml.etree.ElementTree as ET

def sibling_module(name: str):
    path = Path(__file__).with_name(name + ".py")
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


runtime_closure = sibling_module("task_workspace_runtime_closure")


UI_TARGET = "LorvexMobileUITests"
UI_CASE = "TaskWorkspaceIntegrationTests/testVisualTaskCompletionSurvivesRelaunch"
UI_SELECTOR = f"{UI_TARGET}/{UI_CASE}"
HOST_UI_CASES = (
    "HanlinSDKIntegrationTests/testOriginalComposerInsideLorvex",
    "HanlinSDKIntegrationTests/testHebrewCloudAndChatGPTSettings",
    "HanlinSDKIntegrationTests/testMCPConnectionUsesCloudAccount",
    "HanlinSDKIntegrationTests/testChatGPTSignInCanBeCancelledAndRestarted",
)
HOST_UI_SELECTORS = tuple(f"{UI_TARGET}/{case}" for case in HOST_UI_CASES)
UNIT_SUITES = (
    "MobileTaskWorkspaceTests",
    "LorvexHanlinTaskWorkspaceTests",
    "LorvexHanlinAgentTests",
    "SwiftLorvexCoreServiceInProgressTests",
    "LorvexHanlinPresentationStateTests",
    "LorvexCloudAccountSyncTests",
)
UNIT_SUITE_NAMES = {
    "MobileTaskWorkspaceTests", "LorvexHanlinTaskWorkspaceTests",
    "LorvexHanlinAgentTests", "Core service in_progress",
    "LorvexHanlinPresentationStateTests", "Lorvex Cloud account sync",
}
UNIT_FUNCTIONS = (
    "appMetadataMatchesAppleDistributionIdentity",
    "appMetadataUsesSharedProductMetadata",
    "publicContactURLsPointAtLorvexAppNotGitHub",
    "backgroundDatabaseWorkHoldsABackgroundTaskThatSuspendsOnExpiry",
    "backgroundFlushWritesAutosaveDraftsBeforeItsSyncPass",
    "backgroundWakesReachTheStoreAndSyncBeforeReminders",
    "backgroundWakesAdoptWhatTheyApplied",
)
REQUIRED_UNIT_TESTS = (
    "dependenciesUseOriginalIDsAndRejectCyclesWithoutLosingOtherFields",
    "boardUsesCanonicalBlockedStartAndDoesNotPartiallyReopen",
    "cancelledAndSomedayRemainEditableButAreNotReady",
    "workspaceEditsSurviveStoreReopenAndPreserveIndependentDates",
    "workspaceIncludesIndependentTasksAndKeepsListAndRootScopes",
    "workspaceInventoryIsBoundedAndReportsMoreIndependentTasks",
    "workspaceCommitsBeforeSlowPublicationsAndCoalescesLatestState",
    "toolsWriteRealDependenciesAndReturnLiveViewDescriptors",
    "failedOrMalformedToolNeverCreatesAWorkspaceAndReplayIsStable",
    "workspaceDescriptorCountsIndependentTasksAcrossStatuses",
    "visualWorkspaceMutationsConvergeThroughCanonicalCloudSync",
    "catalogValidatesAndIncludes28ScopedTools",
    "readsAndDenyByDefaultCannotModifyTasks",
    "approvedCreateAndIdempotentReplay",
    "staleContextDoesNotWrite",
    "remoteBridgeRequiresLiveApprovalAndIsIdempotent",
    "remoteBridgeRejectsUnknownToolAndMalformedArguments",
    "activityKeepsDistinctCallsAndObservedResultState",
    "cancellationCannotPublishIntoTheNextRequest",
    "changedCredentialCreatesADifferentProviderIdentity",
    "sourcesAreObservedDeduplicatedAndSafeForNavigation",
    "failedOrCancelledToolCannotBecomeACompletedReceipt",
    "interruptedFirstSyncBindsBeforeNetworkAndRejectsAnotherAccount",
    "lostPushReceiptAndRestartPreserveDataWithoutDuplicates",
    "concurrentServerLifecycleAndLocalTitleUseCanonicalJoin",
    "logoutInvalidatesAnInflightPullBeforeItCanApplyOrCheckpoint",
    "regressingCursorIsRejectedWithoutChangingCheckpoint",
    "failedBackfillIsNotMarkedInitializedAndReseedIsRetried",
    "malformedPayloadDoesNotAdvanceTheCursor",
    "foregroundBeforeSavedAccountRestorationStillStartsSync",
    "oracleBindingKeepsCloudKitOffThroughLogoutAndFactoryRecreation",
    "unauthorizedAccessRefreshesExactlyOnceAndKeepsAccountIdentity",
) + UNIT_FUNCTIONS
MINIMUM_UNIT_TESTS = 49  # 7 workspace + 3 workspace agent + 6 agent + 10 core + 5 state + 11 cloud + 7 functions.
DEVICE_TYPES = {
    "iphone": "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro",
    "ipad": "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB",
}
MATRIX = ("iphone-en", "iphone-he", "ipad-en", "ipad-he")
KIT_URL = "https://github.com/davidpovarsky/task-visualization-kit.git"
MODES = ("graph", "board", "timeline", "network", "table")
PLAN_METHOD = "canonicalAgentExecutesNamespacedToolAndContinuesExactlyOnce"
PLAN_SELECTOR = "HanlinChatGPTPlanTests/" + PLAN_METHOD
PLAN_INPUTS = {
    "HanlinChatGPTPlanClient.swift": (
        "Packages/HanlinPlatform/Sources/HanlinChatCore/HanlinChatGPTPlanClient.swift",
        "14f8bc46a2590eb483b94d292e05a37d732cb34af207872faf897abe50bc3aab",
    ),
    "HanlinChatGPTPlanWire.swift": (
        "Packages/HanlinPlatform/Sources/HanlinChatCore/HanlinChatGPTPlanWire.swift",
        "18fed34ca6de1742f18b5b59bd3b4774103acfce57e44803ff537818e8327900",
    ),
    "verify_chatgpt_plan_contract.swift": (
        "Scripts/Tests/verify_chatgpt_plan_contract.swift",
        "e9726a19dcd4f3ef1487dc5ad548d44825991011dccc1663e8c92e88076057f7",
    ),
    "HanlinChatGPTPlanTests.swift": (
        "Packages/HanlinPlatform/Tests/HanlinChatCoreTests/HanlinChatGPTPlanTests.swift",
        "d2f061d50a2deabf73847afecd1c78d1577ce6bca1ce4390e5a4161d140bde55",
    ),
}


def utc() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat()


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def write_json(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(path.suffix + ".tmp")
    temp.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")
    temp.replace(path)


def targets(manifest: dict):
    if "TestConfigurations" in manifest:
        for configuration in manifest["TestConfigurations"]:
            for target in configuration.get("TestTargets", []):
                if target.get("BlueprintName") == UI_TARGET:
                    yield target
    elif isinstance(manifest.get(UI_TARGET), dict):
        yield manifest[UI_TARGET]


def test_cases(nodes: list[dict]):
    for node in nodes:
        if node.get("nodeType") == "Test Case":
            yield node
        yield from test_cases(node.get("children", []))


def unit_xml_evidence(output: Path) -> tuple[Path | None, list[dict], list[dict]]:
    combined = ET.Element("testsuites")
    sources = []
    for path in (output / "unit-results.xml", output / "unit-results-swift-testing.xml"):
        if not path.exists():
            continue
        root = ET.parse(path).getroot()
        suites = [root] if root.tag == "testsuite" else root.findall("testsuite")
        for suite in suites:
            combined.append(suite)
        sources.append({"path": str(path), "sha256": digest(path)})
    if not sources:
        return None, [], []
    destination = output / "unit-results-combined.xml"
    ET.ElementTree(combined).write(destination, encoding="utf-8", xml_declaration=True)
    cases = []
    for case in combined.iter("testcase"):
        status = "Failed" if case.find("failure") is not None or case.find("error") is not None else (
            "Skipped" if case.find("skipped") is not None else "Passed")
        identifier = "/".join((
            case.get("classname", "").replace(".", "/"),
            case.get("name", "").split("(", 1)[0],
        ))
        cases.append({**case.attrib, "identifier": identifier, "result": status})
    return destination, cases, sources


def stop_process(process: subprocess.Popen) -> None:
    if process.poll() is not None:
        return
    os.killpg(process.pid, signal.SIGTERM)
    try:
        process.wait(timeout=10)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.wait(timeout=10)


