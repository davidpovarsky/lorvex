"""Native Xcode build, simulator matrix and screenshot evidence operations."""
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


class NativeRuntimeMixin:
    def build(self):
        self.project_dir.mkdir(parents=True, exist_ok=True)
        self.run("xcodegen", [
            "xcodegen", "--spec", str(self.apple / "Config/XcodeGen/project.yml"),
            "--project", str(self.project_dir), "--project-root", str(self.apple), "--quiet",
        ])
        lock = self.project / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        lock.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(self.apple / "Config/XcodeGen/Package.resolved", lock)
        code, log = self.run("native-build-for-testing", self.build_command(), timeout=3600, check=False)
        if code:
            self.receipt["build"] = {"result": "failed", "exitCode": code, "log": str(log)}
            self.save()
            raise RuntimeError("Native build-for-testing failed.")
        products = self.dd / "Build/Products"
        candidates = [
            p for p in products.glob(
                f"{UI_TARGET}_iphonesimulator{self.receipt['simulatorSDK']}-*.xctestrun"
            ) if ".workspace-" not in p.name
        ]
        if len(candidates) != 1:
            raise RuntimeError(f"Expected one original build-produced xctestrun, found {candidates}")
        manifest = candidates[0]
        if not list(targets(plistlib.loads(manifest.read_bytes()))):
            raise RuntimeError("Build-produced xctestrun has no LorvexMobileUITests target.")
        app = products / "Debug-iphonesimulator/LorvexMobileApp.app"
        info = plistlib.loads((app / "Info.plist").read_bytes())
        if info["CFBundleIdentifier"] != "com.itorah.lorvex":
            raise RuntimeError("Unexpected tested application identity.")
        closure = runtime_closure.capture(app, manifest)
        closure_path = self.out / "runtime-binary-closure-build.json"
        write_json(closure_path, closure)
        result = {
            "sourceSHA": self.args.expected_sha, "sourceTree": self.receipt["sourceTree"],
            "result": "passed", "exitCode": code, "log": str(log), "logSHA256": digest(log),
            "xctestrun": str(manifest), "xctestrunSHA256": digest(manifest),
            "application": str(app),
            "productInfo": {key: info.get(key) for key in (
                "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
                "MinimumOSVersion", "DTSDKName", "DTXcodeBuild",
            )},
            "binarySHA256": closure["machOBinaries"],
            "runtimeBinaryClosure": closure,
            "runtimeBinaryClosureArtifact": {"path": str(closure_path), "sha256": digest(closure_path)},
        }
        self.assert_source()
        self.receipt["build"] = result
        write_json(self.out / "build-receipt.json", result)
        self.save()

    def load_build(self) -> dict:
        path = self.args.build_receipt or self.out / "build-receipt.json"
        result = json.loads(path.read_text())
        if result.get("sourceSHA") != self.args.expected_sha or result.get("result") != "passed":
            raise RuntimeError("UI requires a passing build receipt for this exact source SHA.")
        if digest(Path(result["xctestrun"])) != result["xctestrunSHA256"]:
            raise RuntimeError("Original xctestrun changed since its recorded build.")
        for path, expected in result["binarySHA256"].items():
            if digest(Path(path)) != expected:
                raise RuntimeError("Built application binary changed: " + path)
        artifact = result["runtimeBinaryClosureArtifact"]
        closure_path = Path(artifact["path"])
        if digest(closure_path) != artifact["sha256"]:
            raise RuntimeError("Build runtime closure artifact changed.")
        recorded = result["runtimeBinaryClosure"]
        if json.loads(closure_path.read_text()) != recorded:
            raise RuntimeError("Build runtime closure artifact disagrees with its receipt.")
        observed = runtime_closure.capture(Path(result["application"]), Path(result["xctestrun"]))
        if observed != recorded or result["binarySHA256"] != observed["machOBinaries"]:
            raise RuntimeError("Native runtime or XCTest binary closure changed after the build.")
        self.receipt["testedBuildReceipt"] = str(self.args.build_receipt or self.out / "build-receipt.json")
        self.receipt["testedBuildReceiptSHA256"] = digest(Path(self.receipt["testedBuildReceipt"]))
        return result

    def record_runtime_closure(self, record: dict, case_dir: Path, stage: str):
        build = self.load_build()
        path = case_dir / f"runtime-binary-closure-{stage}.json"
        write_json(path, build["runtimeBinaryClosure"])
        record["runtimeBinaryClosure" + stage.title()] = {"path": str(path), "sha256": digest(path)}
        if stage == "after":
            record["runtimeBinaryClosureUnchanged"] = True
        self.save()

    def prepare_system_services(self, key: str, simulator: str, application: str):
        path = Path(__file__).with_name("task_workspace_notification_readiness.py")
        self.receipt["systemServiceReadinessHelper"] = {"path": str(path), "sha256": digest(path)}
        self.save()
        sibling_module("task_workspace_notification_readiness").prepare(self, key, simulator, application)

    def language_manifest(self, original: Path, language: str) -> Path:
        manifest = plistlib.loads(original.read_bytes())
        entries = list(targets(manifest))
        if not entries:
            raise RuntimeError("No UI target to configure in xctestrun.")
        for target in entries:
            target.setdefault("EnvironmentVariables", {}).update({
                "LORVEX_TEST_LANGUAGE": language,
                "LORVEX_TEST_SOURCE_SHA": self.args.expected_sha,
                "LORVEX_TEST_RUN_ID": self.out.name,
            })
            target.setdefault("UITargetAppEnvironmentVariables", {})["LORVEX_CLOUD_SYNC"] = "off"
        # Keep __TESTROOT__ anchored to the original Build/Products directory.
        path = original.with_name(original.stem + ".workspace-" + language + ".xctestrun")
        path.write_bytes(plistlib.dumps(manifest, sort_keys=False))
        return path

    def extract_case(self, record: dict, case_dir: Path):
        result = Path(record["xcresult"])
        summary = self.json_command(record["key"] + "-summary", [
            "xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result),
        ])
        tree = self.json_command(record["key"] + "-tests", [
            "xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(result),
        ])
        write_json(case_dir / "summary.json", summary)
        write_json(case_dir / "tests.json", tree)
        matching = [
            case for case in test_cases(tree.get("testNodes", []))
            if UI_CASE in case.get("nodeIdentifier", "") or (
                case.get("name", "").rstrip("()") == UI_CASE.rsplit("/", 1)[1]
            )
        ]
        record.update({"summary": summary, "testCases": matching})
        attachments = case_dir / "attachments"
        self.run(record["key"] + "-attachments", [
            "xcrun", "xcresulttool", "export", "attachments",
            "--path", str(result), "--output-path", str(attachments),
        ])
        manifest = json.loads((attachments / "manifest.json").read_text())
        record["attachmentManifestSHA256"] = digest(attachments / "manifest.json")
        exports = []
        screenshots = {}
        proof = None
        prefix = f"Lorvex {record['language']} - "
        for test in manifest:
            for attachment in test.get("attachments", []):
                path = (attachments / attachment["exportedFileName"]).resolve()
                if not path.is_relative_to(attachments.resolve()) or not path.is_file():
                    raise RuntimeError("Invalid exported attachment path.")
                label = attachment["suggestedHumanReadableName"]
                item = {**attachment, "testIdentifier": test["testIdentifier"],
                        "path": str(path), "sha256": digest(path), "size": path.stat().st_size}
                exports.append(item)
                if label.startswith(prefix + "workspace persistence receipt"):
                    proof = json.loads(path.read_text())
                    record["persistenceAttachment"] = item
                for mode in MODES:
                    if label.startswith(prefix + f"live {mode} with connected real tasks") and path.suffix.lower() == ".png":
                        representative = self.out / "screenshots" / f"{record['key']}-{mode}.png"
                        representative.parent.mkdir(exist_ok=True)
                        shutil.copyfile(path, representative)
                        screenshots[mode] = {
                            "path": str(representative), "sha256": digest(representative),
                            "originalAttachment": item,
                        }
        write_json(case_dir / "attachments-index.json", exports)
        record["screenshots"] = screenshots
        record["persistenceProof"] = proof
        proof_ok = bool(proof) and (
            proof.get("sourceSHA") == self.args.expected_sha
            and proof.get("language") == record["language"]
            and proof.get("taskID") and proof.get("prerequisiteID")
            and proof["taskID"] != proof["prerequisiteID"]
            and proof.get("restartObserved") is True
            and proof.get("completedAfterRelaunch") is True
            and proof.get("dueDatePreservedAfterRelaunch") is True
            and proof.get("reopenedInCanonicalDetail") is True
        )
        record["appRestartPersistenceVerified"] = bool(proof_ok)
        record["result"] = "passed" if (
            record["exitCode"] == 0 and summary.get("result") == "Passed"
            and summary.get("passedTests") == 1 and summary.get("failedTests") == 0
            and summary.get("skippedTests") == 0 and len(matching) == 1
            and matching[0].get("result") == "Passed" and set(screenshots) == set(MODES)
            and proof_ok
        ) else "failed"

    def simulator_inventory(self):
        runtimes = self.json_command("simulator-runtimes", ["xcrun", "simctl", "list", "runtimes", "-j"])
        types = self.json_command("simulator-device-types", ["xcrun", "simctl", "list", "devicetypes", "-j"])
        runtime = next((
            x for x in runtimes["runtimes"] if x["identifier"] == self.args.runtime
            and x.get("isAvailable") and not x.get("isInternal") and x.get("platform") == "iOS"
        ), None)
        if not runtime:
            raise RuntimeError("Requested noninternal iOS runtime is unavailable.")
        supported = {x["identifier"] for x in runtime.get("supportedDeviceTypes", [])}
        installed = {x["identifier"] for x in types["devicetypes"]}
        if not set(DEVICE_TYPES.values()).issubset(supported & installed):
            raise RuntimeError("Requested runtime does not support both installed test device types.")
        self.receipt["simulatorInventory"] = {"runtime": runtime, "deviceTypes": DEVICE_TYPES}

    def ui(self):
        build = self.load_build()
        self.simulator_inventory()
        original = Path(build["xctestrun"])
        manifests = {language: self.language_manifest(original, language) for language in ("en", "he")}
        for key in self.args.cases:
            family, language = key.split("-")
            case_dir = self.out / key
            case_dir.mkdir()
            record = {
                "key": key, "sourceSHA": self.args.expected_sha, "startedUTC": utc(),
                "family": family, "language": language, "region": "IL" if language == "he" else "US",
                "runtime": self.args.runtime, "deviceType": DEVICE_TYPES[family],
                "selector": UI_SELECTOR, "result": "running",
                "xctestrun": str(manifests[language]), "xctestrunSHA256": digest(manifests[language]),
                "xcresult": str(case_dir / "result.xcresult"),
                "freshSimulator": True, "appRestartPersistenceVerified": False,
            }
            self.receipt["cases"].append(record)
            self.save()
            simulator = None
            try:
                _, log = self.run(key + "-create", [
                    "xcrun", "simctl", "create",
                    f"Lorvex-visual-{key}-{self.args.expected_sha[:8]}-{uuid.uuid4().hex[:6]}",
                    DEVICE_TYPES[family], self.args.runtime,
                ])
                simulator = log.read_text().strip()
                uuid.UUID(simulator)  # Never target an unvalidated or preexisting identifier.
                record["simulatorID"] = simulator
                self.save()
                self.run(key + "-boot", ["xcrun", "simctl", "boot", simulator])
                self.run(key + "-bootstatus", ["xcrun", "simctl", "bootstatus", simulator, "-b"], timeout=180)
                self.record_runtime_closure(record, case_dir, "before")
                self.prepare_system_services(key, simulator, build["application"])
                sibling_module("task_workspace_drag_readiness").prepare(self, key, simulator)
                code, log = self.run(
                    key + "-test", self.ui_command(manifests[language], simulator, language, Path(record["xcresult"])),
                    timeout=900, check=False,
                )
                record.update({"exitCode": code, "log": str(log), "logSHA256": digest(log)})
                if Path(record["xcresult"]).is_dir():
                    self.extract_case(record, case_dir)
                else:
                    record["result"] = "failed"
                    record["error"] = "No xcresult was produced."
            except BaseException as error:
                record["result"] = "failed"
                record["error"] = str(error)
                raise
            finally:
                if simulator:
                    self.run(key + "-shutdown", ["xcrun", "simctl", "shutdown", simulator], check=False)
                try:
                    self.record_runtime_closure(record, case_dir, "after")
                except Exception as error:
                    record.update(result="failed", error=str(error), runtimeBinaryClosureUnchanged=False)
                if simulator:
                    if record["result"] == "passed":
                        code, _ = self.run(key + "-delete", ["xcrun", "simctl", "delete", simulator], check=False)
                        record["simulatorDeleted"] = code == 0
                    else:
                        record["simulatorPreservedForDebugging"] = True
                record["finishedUTC"] = utc()
                write_json(case_dir / "case-receipt.json", record)
                self.save()
                self.publish_screenshots()
            if record["result"] != "passed":
                raise RuntimeError(f"{key} failed; remaining configurations were not run.")
    def extract_host_ui(self, record: dict, case_dir: Path):
        result = Path(record["xcresult"])
        summary = self.json_command("hanlin-host-summary", [
            "xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result),
        ])
        tree = self.json_command("hanlin-host-tests", [
            "xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(result),
        ])
        write_json(case_dir / "summary.json", summary)
        write_json(case_dir / "tests.json", tree)
        cases = list(test_cases(tree.get("testNodes", [])))
        matched = {
            expected: [
                case for case in cases
                if case.get("nodeIdentifier", "").removesuffix("()") in (
                    expected, UI_TARGET + "/" + expected,
                )
            ] for expected in HOST_UI_CASES
        }
        record.update({"summary": summary, "matchedCases": matched})
        attachments = case_dir / "attachments"
        self.run("hanlin-host-attachments", [
            "xcrun", "xcresulttool", "export", "attachments",
            "--path", str(result), "--output-path", str(attachments),
        ])
        manifest_path = attachments / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        record["attachmentManifestSHA256"] = digest(manifest_path)
        exports = []
        screenshots = []
        for test in manifest:
            for attachment in test.get("attachments", []):
                path = (attachments / attachment["exportedFileName"]).resolve()
                if not path.is_relative_to(attachments.resolve()) or not path.is_file():
                    raise RuntimeError("Invalid exported host attachment path.")
                item = {**attachment, "testIdentifier": test["testIdentifier"],
                        "path": str(path), "sha256": digest(path), "size": path.stat().st_size}
                exports.append(item)
                label = attachment.get("suggestedHumanReadableName", "")
                if path.suffix.lower() == ".png" and label.startswith("Lorvex - "):
                    slug = re.sub(r"[^a-z0-9]+", "-", label.lower()).strip("-")[:90]
                    representative = self.out / "screenshots" / ("host-ipad-" + slug + ".png")
                    representative.parent.mkdir(exist_ok=True)
                    shutil.copyfile(path, representative)
                    screenshots.append({
                        "label": label, "path": str(representative),
                        "sha256": digest(representative), "originalAttachment": item,
                    })
        write_json(case_dir / "attachments-index.json", exports)
        record["screenshots"] = screenshots
        record["result"] = "passed" if (
            record["exitCode"] == 0 and summary.get("result") == "Passed"
            and summary.get("passedTests") == len(HOST_UI_CASES)
            and summary.get("failedTests") == 0 and summary.get("skippedTests") == 0
            and len(cases) == len(HOST_UI_CASES)
            and all(len(matches) == 1 and matches[0].get("result") == "Passed"
                    for matches in matched.values())
        ) else "failed"

    def host_ui(self):
        build = self.load_build()
        if "simulatorInventory" not in self.receipt:
            self.simulator_inventory()
        manifest = self.language_manifest(Path(build["xctestrun"]), "en")
        key = "hanlin-host-ipad"
        case_dir = self.out / key
        case_dir.mkdir()
        record = {
            "key": key, "sourceSHA": self.args.expected_sha, "startedUTC": utc(),
            "family": "ipad", "languages": ["en", "he"],
            "runtime": self.args.runtime, "deviceType": DEVICE_TYPES["ipad"],
            "selectors": list(HOST_UI_SELECTORS), "result": "running",
            "xctestrun": str(manifest), "xctestrunSHA256": digest(manifest),
            "xcresult": str(case_dir / "result.xcresult"), "freshSimulator": True,
        }
        self.receipt["hostUI"] = record
        self.save()
        simulator = None
        try:
            _, log = self.run(key + "-create", [
                "xcrun", "simctl", "create",
                f"Lorvex-host-ipad-{self.args.expected_sha[:8]}-{uuid.uuid4().hex[:6]}",
                DEVICE_TYPES["ipad"], self.args.runtime,
            ])
            simulator = log.read_text().strip()
            uuid.UUID(simulator)
            record["simulatorID"] = simulator
            self.save()
            self.run(key + "-boot", ["xcrun", "simctl", "boot", simulator])
            self.run(key + "-bootstatus", ["xcrun", "simctl", "bootstatus", simulator, "-b"], timeout=180)
            self.record_runtime_closure(record, case_dir, "before")
            self.prepare_system_services(key, simulator, build["application"])
            code, log = self.run(
                key + "-test", self.ui_command(
                    manifest, simulator, "en", Path(record["xcresult"]), HOST_UI_SELECTORS,
                ), timeout=1200, check=False,
            )
            record.update({"exitCode": code, "log": str(log), "logSHA256": digest(log)})
            if Path(record["xcresult"]).is_dir():
                self.extract_host_ui(record, case_dir)
            else:
                record.update({"result": "failed", "error": "No xcresult was produced."})
        except BaseException as error:
            record.update({"result": "failed", "error": str(error)})
            raise
        finally:
            if simulator:
                self.run(key + "-shutdown", ["xcrun", "simctl", "shutdown", simulator], check=False)
            try:
                self.record_runtime_closure(record, case_dir, "after")
            except Exception as error:
                record.update(result="failed", error=str(error), runtimeBinaryClosureUnchanged=False)
            if simulator:
                if record["result"] == "passed":
                    code, _ = self.run(key + "-delete", ["xcrun", "simctl", "delete", simulator], check=False)
                    record["simulatorDeleted"] = code == 0
                else:
                    record["simulatorPreservedForDebugging"] = True
            record["finishedUTC"] = utc()
            write_json(case_dir / "case-receipt.json", record)
            write_json(self.out / "host-representative-screenshots.json", record.get("screenshots", []))
            self.save()
        if record["result"] != "passed":
            raise RuntimeError("Required Hanlin host UI acceptance failed; inspect its exact case receipt.")

    def publish_screenshots(self):
        screenshots = [
            {"case": case["key"], "language": case["language"], "family": case["family"],
             "mode": mode, **item}
            for case in self.receipt["cases"] for mode, item in case.get("screenshots", {}).items()
        ]
        write_json(self.out / "representative-screenshots.json", screenshots)

