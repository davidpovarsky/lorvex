#!/usr/bin/env python3
"""Prepare or execute focused Lorvex native acceptance on the coordinated Mac.

Default behavior prints a plan only. --execute is for the explicitly granted
Mac validation slot. This controller never archives, uploads, pushes, changes
global Git settings, or reuses a simulator containing an account.
"""
from __future__ import annotations

from task_workspace_native_common import (
    argparse,
    dt,
    fcntl,
    hashlib,
    importlib,
    json,
    os,
    Path,
    plistlib,
    re,
    shutil,
    signal,
    subprocess,
    sys,
    time,
    uuid,
    ET,
    sibling_module,
    runtime_closure,
    UI_TARGET,
    UI_CASE,
    UI_SELECTOR,
    HOST_UI_CASES,
    HOST_UI_SELECTORS,
    UNIT_SUITES,
    UNIT_SUITE_NAMES,
    UNIT_FUNCTIONS,
    REQUIRED_UNIT_TESTS,
    MINIMUM_UNIT_TESTS,
    DEVICE_TYPES,
    MATRIX,
    KIT_URL,
    MODES,
    PLAN_METHOD,
    PLAN_SELECTOR,
    PLAN_INPUTS,
    utc,
    digest,
    write_json,
    targets,
    test_cases,
    unit_xml_evidence,
    stop_process,
)
from task_workspace_native_runtime import NativeRuntimeMixin

class Controller(NativeRuntimeMixin):
    def __init__(self, args: argparse.Namespace):
        self.args = args
        self.source = args.source.resolve()
        self.apple = self.source / "apps/apple"
        self.out = args.output.resolve()
        self.dd = args.derived_data.resolve()
        self.packages = (args.source_packages or self.dd / "SourcePackages").resolve()
        self.project_dir = self.apple / "dist/xcode-task-workspace"
        self.project = self.project_dir / "LorvexAppleNative.xcodeproj"
        self.env = os.environ.copy()
        self.env["NO_COLOR"] = "1"
        if args.developer_dir:
            self.env["DEVELOPER_DIR"] = str(args.developer_dir.resolve())
        if args.kit_mirror:
            count = int(self.env.get("GIT_CONFIG_COUNT", "0"))
            self.env[f"GIT_CONFIG_KEY_{count}"] = "url." + args.kit_mirror.resolve().as_uri() + ".insteadOf"
            self.env[f"GIT_CONFIG_VALUE_{count}"] = KIT_URL
            self.env["GIT_CONFIG_COUNT"] = str(count + 1)
        self.ui_env = self.env.copy()
        if args.ui_developer_dir:
            self.ui_env["DEVELOPER_DIR"] = str(args.ui_developer_dir.resolve())
        self.receipt = {
            "schemaVersion": 1,
            "sourceSHA": args.expected_sha,
            "startedUTC": utc(),
            "source": str(self.source),
            "output": str(self.out),
            "derivedData": str(self.dd),
            "sourcePackages": str(self.packages),
            "controllerSHA256": digest(Path(__file__).resolve()),
            "phase": args.phase,
            "requestedCases": args.cases,
            "requiredMatrix": list(MATRIX),
            "requiredHostUICases": list(HOST_UI_CASES),
            "buildJobs": 2,
            "compilerDeveloperDir": self.env.get("DEVELOPER_DIR"),
            "uiDriverDeveloperDir": self.ui_env.get("DEVELOPER_DIR"),
            "result": "running",
            "steps": [],
            "cases": [],
        }

    def save(self):
        write_json(self.out / "receipt.json", self.receipt)

    def raw_git(self, *args: str) -> str:
        return subprocess.check_output(
            ["git", "-C", str(self.source), *args], text=True, env=self.env
        ).strip()

    def assert_source(self):
        actual = self.raw_git("rev-parse", "HEAD")
        if actual != self.args.expected_sha:
            raise RuntimeError(f"Expected source {self.args.expected_sha}, found {actual}")
        dirty = self.raw_git("status", "--porcelain")
        if dirty:
            raise RuntimeError("Source is not clean; preserve and review the changes before native acceptance.")
        self.receipt["sourceTree"] = self.raw_git("rev-parse", "HEAD^{tree}")

    def run(self, name: str, command: list[str], *, timeout: int = 120,
            check: bool = True, ui_driver: bool | None = None) -> tuple[int, Path]:
        command = [str(x) for x in command]
        if ui_driver is None:
            ui_driver = (
                command[:2] in (["xcrun", "simctl"], ["xcrun", "xcresulttool"])
                or (command[0] == "xcodebuild" and "test-without-building" in command)
            )
        command_env = self.ui_env if ui_driver else self.env
        log = self.out / "logs" / f"{len(self.receipt['steps']):03d}-{name}.log"
        log.parent.mkdir(parents=True, exist_ok=True)
        step = {
            "name": name, "command": command, "startedUTC": utc(), "log": str(log),
            "toolchainRole": "ui-driver" if ui_driver else "compiler",
            "developerDir": command_env.get("DEVELOPER_DIR"),
        }
        self.receipt["steps"].append(step)
        self.save()
        started = time.monotonic()
        code = 130
        try:
            with log.open("w") as stream:
                process = subprocess.Popen(
                    command, cwd=self.source, env=command_env, stdout=stream,
                    stderr=subprocess.STDOUT, start_new_session=True
                )
                try:
                    code = process.wait(timeout=timeout)
                except subprocess.TimeoutExpired:
                    step["timedOut"] = True
                    stop_process(process)
                    code = 124
                except BaseException:
                    stop_process(process)
                    raise
        finally:
            step.update({
                "exitCode": code, "finishedUTC": utc(),
                "durationSeconds": round(time.monotonic() - started, 3),
                "logSHA256": digest(log),
            })
            self.save()
            print(json.dumps({"stage": name, "exitCode": code, "log": str(log)}), flush=True)
        if check and code:
            raise RuntimeError(f"{name} failed with exit {code}; see {log}")
        return code, log

    def json_command(self, name: str, command: list[str]) -> dict | list:
        _, log = self.run(name, command)
        return json.loads(log.read_text())

    def unit_command(self):
        # Test.ID includes the module name. A bare suite selector such as
        # LorvexHanlinAgentTests also matches every other suite in that module.
        # Select the unchanged 49 source identities; units() still verifies the
        # exact catalog, console summaries and XML identities independently.
        selectors = [
            "^" + re.escape(item["identifier"].replace("/", ".", 1))
            + r"(?:\([^)]*\))?(?:/|$)"
            for item in sorted(self.unit_catalog().values(), key=lambda item: item["identifier"])
        ]
        return [
            "xcrun", "swift", "test", "--package-path", str(self.apple),
            "--scratch-path", str(self.dd / "SwiftPM"),
            "--disable-automatic-resolution", "--skip-update", "--jobs", "2",
            "--no-parallel", "--filter", "|".join(selectors),
            "--xunit-output", str(self.out / "unit-results.xml"),
        ]

    def plan_engine_command(self):
        harness = (self.args.plan_harness or Path("<configured-plan-harness>")).resolve()
        return [
            "xcrun", "swift", "test", "--package-path", str(harness),
            "--scratch-path", str(harness.parent / "build"),
            "--cache-path", str(harness.parent / "cache"),
            "--force-resolved-versions", "--skip-update", "-j", "2",
            "--disable-xctest", "--enable-swift-testing", "--no-parallel",
            "--filter", PLAN_SELECTOR, "--xunit-output", str(self.out / "plan-engine-results.xml"),
        ]

    def build_command(self):
        return [
            "xcodebuild", "-project", str(self.project), "-scheme", UI_TARGET,
            "-configuration", "Debug", "-destination", "generic/platform=iOS Simulator",
            "-derivedDataPath", str(self.dd), "-clonedSourcePackagesDirPath", str(self.packages),
            "-scmProvider", "system", "-jobs", "2",
            "-onlyUsePackageVersionsFromResolvedFile", "-disableAutomaticPackageResolution",
            "-parallel-testing-enabled", "NO", "-skipMacroValidation",
            "-resultBundlePath", str(self.out / "native-build.xcresult"),
            "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES",
            "CODE_SIGNING_ALLOWED=YES", "CODE_SIGN_IDENTITY=-", "build-for-testing",
        ]

    def ui_command(self, manifest: Path, simulator: str, language: str, result: Path,
                   selectors: tuple[str, ...] = (UI_SELECTOR,)):
        return [
            "xcodebuild", "-xctestrun", str(manifest),
            "-destination", f"platform=iOS Simulator,id={simulator}",
            "-destination-timeout", "90", "-jobs", "2",
            "-parallel-testing-enabled", "NO", "-collect-test-diagnostics", "never",
            "-testLanguage", language, "-testRegion", "IL" if language == "he" else "US",
            "-resultBundlePath", str(result),
            *("-only-testing:" + selector for selector in selectors),
            "test-without-building",
        ]

    def plan(self) -> dict:
        return {
            "mode": "plan-only; no build, test, or simulator action",
            "sourceSHA": self.args.expected_sha,
            "source": str(self.source),
            "output": str(self.out),
            "unitSuites": list(UNIT_SUITES),
            "unitFunctions": list(UNIT_FUNCTIONS),
            "minimumUnitCases": MINIMUM_UNIT_TESTS,
            "unitCommand": self.unit_command(),
            "nativeBuildCommand": self.build_command(),
            "freshPlanEngineCommand": self.plan_engine_command(),
            "freshStandalonePlanContract": "VerifyChatGPTPlanContract.main (all macOS OAuth/wire checks)",
            "compilerDeveloperDir": self.env.get("DEVELOPER_DIR"),
            "uiDriverDeveloperDir": self.ui_env.get("DEVELOPER_DIR"),
            "caseCommands": {
                key: self.ui_command(
                    self.dd / "Build/Products" / f"LorvexMobileUITests.workspace-{key[-2:]}.xctestrun",
                    "<fresh-owned-" + key + "-simulator>", key[-2:],
                    self.out / key / "result.xcresult",
                ) for key in self.args.cases
            },
            "hostUICommand": self.ui_command(
                self.dd / "Build/Products/LorvexMobileUITests.workspace-en.xctestrun",
                "<fresh-owned-host-ipad-simulator>", "en",
                self.out / "hanlin-host-ipad/result.xcresult", HOST_UI_SELECTORS,
            ),
            "runtime": self.args.runtime,
            "deviceTypes": DEVICE_TYPES,
            "archiveOrUpload": False,
        }

    def preflight(self):
        self.assert_source()
        self.receipt["controllerProcess"] = {
            "pid": os.getpid(), "parentPID": os.getppid(),
            "executable": str(Path(sys.executable).resolve()),
        }
        self.receipt["inputSHA256"] = {
            name: digest(self.source / name) for name in (
                "HanlinSDK.lock.json", "apps/apple/Package.swift",
                "apps/apple/Package.resolved", "apps/apple/Config/XcodeGen/project.yml",
                "apps/apple/Config/XcodeGen/Package.resolved",
                "apps/apple/Tests/LorvexMobileUITests/TaskWorkspaceIntegrationTests.swift",
                "apps/apple/Tests/LorvexMobileUITests/HanlinSDKIntegrationTests.swift",
                "apps/apple/script/task_workspace_runtime_closure.py",
                "apps/apple/script/task_workspace_notification_readiness.py",
                "apps/apple/script/task_workspace_drag_readiness.py",
            )
        }
        self.receipt["gitObjects"] = {
            name: self.raw_git("rev-parse", "HEAD:" + name)
            for name in (
                "apps/apple/Sources/LorvexMobile", "apps/apple/Sources/LorvexHanlinAgent",
                "apps/apple/Sources/LorvexCore", "apps/apple/core",
                "apps/apple/Tests/LorvexAppleTests/MobileTaskWorkspaceTests.swift",
                "apps/apple/Tests/LorvexAppleTests/LorvexCloudAccountSyncTests.swift",
                "apps/apple/Tests/LorvexAppleTests/AppMetadataTests.swift",
                "apps/apple/Tests/LorvexAppleTests/NotificationActionsTests.swift",
                "apps/apple/Tests/LorvexAppleTests/MobileReviewTests.swift",
                "apps/apple/Tests/LorvexAppleTests/MobileStoreBackgroundAdoptionTests.swift",
                "apps/apple/Sources/LorvexMobileApp",
                "apps/apple/Tests/LorvexHanlinAgentTests",
                "apps/apple/Tests/LorvexCoreServiceTests/SwiftLorvexCoreServiceInProgressTests.swift",
            )
        }
        for name, command in (
            ("xcode-version", ["xcodebuild", "-version"]),
            ("swift-version", ["xcrun", "swift", "--version"]),
            ("selected-developer", ["xcode-select", "-p"]),
            ("disk", ["df", "-h", str(self.dd)]),
            ("memory", ["memory_pressure"]),
            ("load", ["sysctl", "vm.loadavg"]),
            ("sdk-check", [sys.executable, str(self.apple / "script/install_hanlin_sdk.py"), "--check"]),
            ("acknowledgments", [sys.executable, str(self.apple / "script/verify_acknowledgments.py")]),
        ):
            self.run(name, command)
        self.run("ui-driver-version", ["xcodebuild", "-version"], ui_driver=True)
        _, sdk_log = self.run("simulator-sdk", ["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"])
        self.receipt["simulatorSDK"] = sdk_log.read_text().strip()
        self.save()

    def sdk_plan_acceptance(self):
        if not self.args.plan_harness:
            raise RuntimeError("--plan-harness must name the coordinator-owned original SDK regression harness.")
        harness = self.args.plan_harness.resolve()
        sdk = harness.parent / "source"
        fixture = harness.parent / "plan-contract-source"
        revision = json.loads((self.source / "HanlinSDK.lock.json").read_text())["revision"]
        sdk_head = subprocess.check_output(["git", "-C", str(sdk), "rev-parse", "HEAD"], text=True).strip()
        if sdk_head != revision or subprocess.check_output(
            ["git", "-C", str(sdk), "status", "--porcelain"], text=True
        ).strip():
            raise RuntimeError("Plan harness SDK must be clean at the host's exact SDK revision.")
        inputs = {}
        for filename, (relative, expected) in PLAN_INPUTS.items():
            source = harness / "Tests/HanlinChatCoreTests" / filename if filename.endswith("Tests.swift") else fixture / filename
            if digest(source) != expected:
                raise RuntimeError("Original pinned Plan fixture changed: " + str(source))
            if filename in ("HanlinChatGPTPlanClient.swift", "HanlinChatGPTPlanWire.swift"):
                if digest(self.source / "Vendor/HanlinSDK" / relative) != expected or digest(sdk / relative) != expected:
                    raise RuntimeError("Installed and harness SDK Plan source disagree.")
            inputs[relative] = {"path": str(source), "sha256": expected}
        engine_relative = "Packages/HanlinPlatform/Sources/HanlinChatCore/HanlinAISDKAgentEngine.swift"
        engine_sha = digest(sdk / engine_relative)
        if digest(self.source / "Vendor/HanlinSDK" / engine_relative) != engine_sha:
            raise RuntimeError("The original harness engine differs from the installed app SDK engine.")
        inputs[engine_relative] = {"path": str(sdk / engine_relative), "sha256": engine_sha}
        inputs["harness/Package.swift"] = {"path": str(harness / "Package.swift"), "sha256": digest(harness / "Package.swift")}
        inputs["harness/Package.resolved"] = {"path": str(harness / "Package.resolved"), "sha256": digest(harness / "Package.resolved")}
        self.receipt["sdkPlanInputs"] = {"sdkRevision": revision, "inputs": inputs}
        self.save()

        code, log = self.run("fresh-plan-engine", self.plan_engine_command(), timeout=1800, check=False)
        xml = self.out / "plan-engine-results.xml"
        cases = []
        if xml.exists():
            for case in ET.parse(xml).iter("testcase"):
                result = "Passed" if all(case.find(key) is None for key in ("failure", "error", "skipped")) else "FailedOrSkipped"
                cases.append({**case.attrib, "result": result})
        passed_lines = [
            line.strip() for line in log.read_text().splitlines()
            if re.search(r"[✔✓] Test " + PLAN_METHOD + r"\(\) passed after ", line)
        ]
        accepted = (
            code == 0 and len(cases) == 1 and cases[0]["result"] == "Passed"
            and PLAN_METHOD in cases[0].get("name", "") and len(passed_lines) == 1
            and re.search(r"Test run with 1 test.*passed", log.read_text()) is not None
        )
        engine_record = {
            "sourceSHA": self.args.expected_sha, "sdkRevision": revision,
            "testIdentifier": "HanlinChatCoreTests/" + PLAN_SELECTOR,
            "result": "passed" if accepted else "failed", "exitCode": code,
            "cases": cases, "passedLines": passed_lines, "inputs": inputs,
            "log": str(log), "logSHA256": digest(log),
            "xunitPath": str(xml) if xml.exists() else None,
            "xunitSHA256": digest(xml) if xml.exists() else None,
        }
        self.receipt["sdkPlanEngine"] = engine_record
        write_json(self.out / "sdk-plan-engine-receipt.json", engine_record)
        self.save()
        if not accepted:
            raise RuntimeError("The exact original ChatGPT Plan engine case did not pass.")

        contract_dir = self.out / "sdk-plan-contract-source"
        contract_dir.mkdir()
        contract_files = [
            "HanlinChatGPTPlanClient.swift", "HanlinChatGPTPlanWire.swift", "verify_chatgpt_plan_contract.swift",
        ]
        for filename in contract_files:
            shutil.copyfile(fixture / filename, contract_dir / filename)
        binary = self.out / "verify-chatgpt-plan-contract"
        compile_code, compile_log = self.run("plan-contract-compile", [
            "xcrun", "swiftc", "-swift-version", "6", "-parse-as-library",
            *(str(contract_dir / filename) for filename in contract_files), "-o", str(binary),
        ], timeout=300, check=False)
        contract_record = {
            "sourceSHA": self.args.expected_sha, "sdkRevision": revision,
            "testIdentifier": "Scripts/Tests/verify_chatgpt_plan_contract.swift/VerifyChatGPTPlanContract.main",
            "inputs": {filename: {"path": str(contract_dir / filename), "sha256": digest(contract_dir / filename)} for filename in contract_files},
            "compileExitCode": compile_code, "compileLog": str(compile_log),
            "compileLogSHA256": digest(compile_log), "result": "failed",
        }
        if compile_code == 0:
            run_code, run_log = self.run("plan-contract-execute", [str(binary)], timeout=180, check=False)
            match = re.search(
                r"PASS: (\d+) production SIWC OAuth/wire checks \(macOS CryptoKit/Security fixtures, no live account\)\.",
                run_log.read_text(),
            )
            expected_checks = len(re.findall(r"(?m)^\s*count \+= 1\s*$", (contract_dir / "verify_chatgpt_plan_contract.swift").read_text()))
            contract_record.update({
                "exitCode": run_code, "log": str(run_log), "logSHA256": digest(run_log),
                "binary": str(binary), "binarySHA256": digest(binary),
                "checkCount": int(match[1]) if match else 0, "expectedCheckCount": expected_checks,
                "result": "passed" if run_code == 0 and match and int(match[1]) == expected_checks else "failed",
            })
        self.receipt["sdkPlanContract"] = contract_record
        write_json(self.out / "sdk-plan-contract-receipt.json", contract_record)
        self.save()
        if contract_record["result"] != "passed":
            raise RuntimeError("The original full macOS ChatGPT Plan OAuth/wire contract did not pass.")

    def unit_catalog(self) -> dict:
        # Preserve both the human display label and the original Swift test identifier.
        suite_files = {
            "LorvexAppleTests/MobileTaskWorkspaceTests.swift": "MobileTaskWorkspaceTests",
            "LorvexHanlinAgentTests/LorvexHanlinTaskWorkspaceTests.swift": "LorvexHanlinTaskWorkspaceTests",
            "LorvexHanlinAgentTests/LorvexHanlinAgentTests.swift": "LorvexHanlinAgentTests",
            "LorvexCoreServiceTests/SwiftLorvexCoreServiceInProgressTests.swift": "SwiftLorvexCoreServiceInProgressTests",
            "LorvexHanlinAgentTests/LorvexHanlinPresentationStateTests.swift": "LorvexHanlinPresentationStateTests",
            "LorvexAppleTests/LorvexCloudAccountSyncTests.swift": "LorvexCloudAccountSyncTests",
        }
        function_files = {
            "LorvexAppleTests/AppMetadataTests.swift": "",
            "LorvexAppleTests/NotificationActionsTests.swift": "",
            "LorvexAppleTests/MobileReviewTests.swift": "",
            "LorvexAppleTests/MobileStoreBackgroundAdoptionTests.swift": "",
        }
        catalog = {}
        for relative, suite in {**suite_files, **function_files}.items():
            path = self.apple / "Tests" / relative
            pending = False
            display = None
            for line in path.read_text().splitlines():
                if "@Test" in line:
                    pending = True
                    named = re.search(r'@Test\("([^"]+)"', line)
                    display = named[1] if named else None
                function = re.search(r"\bfunc (\w+)\(", line) if pending else None
                if not function:
                    continue
                pending = False
                if not suite and function[1] not in UNIT_FUNCTIONS:
                    continue
                label = display or function[1] + "()"
                identifier = "/".join(x for x in (relative.split("/")[0], suite, function[1]) if x)
                if label in catalog:
                    raise RuntimeError("Ambiguous native unit case display label: " + label)
                catalog[label] = {
                    "identifier": identifier, "function": function[1],
                    "sourcePath": str(path.relative_to(self.source)), "sourceSHA256": digest(path),
                }
        if len(catalog) != MINIMUM_UNIT_TESTS:
            raise RuntimeError(f"Expected {MINIMUM_UNIT_TESTS} source-declared scoped unit cases, found {len(catalog)}.")
        return catalog

    def units(self):
        catalog = self.unit_catalog()
        code, log = self.run("focused-units", self.unit_command(), timeout=3600, check=False)
        passed = []
        suites = set()
        summary_counts = []
        for raw in log.read_text().splitlines():
            line = re.sub(r"\x1b\[[0-9;]*m", "", raw).strip()
            case = re.match(r"^[✔✓]\ufe0f? Test (?!run with )(.+?) passed after ([0-9.]+) seconds\.", line)
            if case:
                declared = catalog.get(case[1].strip('"'), {})
                passed.append({
                    "name": case[1], "result": "Passed", "durationSeconds": float(case[2]), **declared,
                })
            suite = re.match(r"^[✔✓]\ufe0f? Suite (.+?) passed after ", line)
            if suite:
                suites.add(suite[1].strip('"'))
            summary = re.search(r"Test run with (\d+) tests .*passed", line)
            if summary:
                summary_counts.append(int(summary[1]))
        summary_count = sum(summary_counts)
        missing = [name for name in REQUIRED_UNIT_TESTS if not any(name + "(" in x["name"] for x in passed)]
        xml, xml_cases, xml_sources = unit_xml_evidence(self.out)
        expected_identifiers = {item["identifier"] for item in catalog.values()}
        xml_identifiers = {item["identifier"] for item in xml_cases}
        missing_identifiers = sorted(
            {item["identifier"] for item in catalog.values()}
            - {item.get("identifier") for item in passed}
        )
        accepted = (
            code == 0 and not missing_identifiers and bool(summary_counts) and summary_count == len(passed)
            and len(passed) == MINIMUM_UNIT_TESTS and not missing and UNIT_SUITE_NAMES.issubset(suites)
            and xml_identifiers == expected_identifiers and len(xml_cases) == len(expected_identifiers)
            and not any(case["result"] != "Passed" for case in xml_cases)
        )
        result = {
            "sourceSHA": self.args.expected_sha, "exitCode": code,
            "result": "passed" if accepted else "failed",
            "suites": sorted(suites), "cases": passed, "caseCount": len(passed),
            "summaryCount": summary_count, "missingRequiredTests": missing,
            "missingRequiredSuites": sorted(UNIT_SUITE_NAMES - suites),
            "minimumRequiredCases": MINIMUM_UNIT_TESTS,
            "missingRequiredIdentifiers": missing_identifiers,
            "expectedCaseCatalog": catalog,
            "log": str(log), "logSHA256": digest(log),
            "moduleSummaryCounts": summary_counts,
            "xunitPath": str(xml) if xml else None,
            "xunitSHA256": digest(xml) if xml else None, "xunitCases": xml_cases,
            "xunitSources": xml_sources,
            "missingXMLIdentifiers": sorted(expected_identifiers - xml_identifiers),
            "unexpectedXMLIdentifiers": sorted(xml_identifiers - expected_identifiers),
        }
        self.receipt["unit"] = result
        write_json(self.out / "unit-receipt.json", result)
        self.save()
        if not accepted:
            raise RuntimeError("Focused unit evidence is incomplete or failed; inspect unit-receipt.json and its log.")


    def execute(self) -> int:
        if sys.platform != "darwin":
            raise RuntimeError("Native validation must execute on the coordinated Apple runner.")
        if self.out.is_relative_to(self.source) or self.dd.is_relative_to(self.source):
            raise RuntimeError("Evidence and DerivedData must remain outside the exact source checkout.")
        if self.out.exists():
            raise RuntimeError("Output already exists; use a unique evidence directory to preserve prior results.")
        self.assert_source()
        self.out.mkdir(parents=True)
        self.dd.mkdir(parents=True, exist_ok=True)
        self.save()
        with (self.dd / ".lorvex-task-workspace-validation.lock").open("a+") as lock:
            try:
                fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                self.receipt.update({
                    "result": "failed", "finishedUTC": utc(),
                    "error": "Another Lorvex validation owns this DerivedData directory.",
                })
                self.save()
                raise RuntimeError(self.receipt["error"])
            lock.seek(0)
            lock.truncate()
            lock.write(json.dumps({"pid": os.getpid(), "sourceSHA": self.args.expected_sha, "startedUTC": utc()}))
            lock.flush()
            try:
                self.preflight()
                if self.args.phase in ("unit", "all"):
                    self.sdk_plan_acceptance()
                    self.units()
                if self.args.phase in ("build", "all"):
                    self.build()
                if self.args.phase in ("ui", "all"):
                    self.ui()
                if self.args.phase in ("ui", "host-ui", "all"):
                    self.host_ui()
                self.assert_source()
                self.receipt["trackedSourceCleanAfter"] = True
                self.receipt["result"] = "passed"
            except BaseException as error:
                self.receipt["result"] = "failed"
                self.receipt["error"] = str(error)
                self.receipt["trackedSourceCleanAfter"] = not bool(self.raw_git("status", "--porcelain"))
            finally:
                self.receipt["finishedUTC"] = utc()
                self.receipt["matrixComplete"] = {
                    case["key"] for case in self.receipt["cases"] if case["result"] == "passed"
                } == set(MATRIX)
                self.receipt["requiredHostUIComplete"] = self.receipt.get("hostUI", {}).get("result") == "passed"
                self.save()
        print(json.dumps({
            "result": self.receipt["result"], "receipt": str(self.out / "receipt.json"),
            "matrixComplete": self.receipt["matrixComplete"],
        }), flush=True)
        return 0 if self.receipt["result"] == "passed" else 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parents[3])
    parser.add_argument("--expected-sha", required=True)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--derived-data", required=True, type=Path)
    parser.add_argument("--source-packages", type=Path)
    parser.add_argument("--kit-mirror", type=Path)
    parser.add_argument("--developer-dir", type=Path)
    parser.add_argument("--ui-developer-dir", type=Path, help="Per-process simulator/test driver, separate from the compiler.")
    parser.add_argument("--plan-harness", type=Path, help="Existing original SDK test harness; required for executing unit/all phases.")
    parser.add_argument("--runtime", default="com.apple.CoreSimulator.SimRuntime.iOS-27-2")
    parser.add_argument("--phase", choices=("unit", "build", "ui", "host-ui", "all"), default="all")
    parser.add_argument("--build-receipt", type=Path, help="Reuse a verified build for this exact SHA during --phase ui or host-ui.")
    parser.add_argument("--cases", default=",".join(MATRIX), help="Comma-separated focused UI cases; default is the four-case matrix.")
    parser.add_argument("--execute", action="store_true", help="Execute only after the coordinator explicitly grants the heavy Mac slot.")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.expected_sha):
        parser.error("--expected-sha must be a full immutable commit.")
    args.cases = args.cases.split(",")
    if not args.cases or len(set(args.cases)) != len(args.cases) or not set(args.cases).issubset(MATRIX):
        parser.error("--cases must select distinct iphone-en, iphone-he, ipad-en, ipad-he entries.")
    controller = Controller(args)
    if not args.execute:
        print(json.dumps(controller.plan(), indent=2))
        return 0
    return controller.execute()


if __name__ == "__main__":
    raise SystemExit(main())
