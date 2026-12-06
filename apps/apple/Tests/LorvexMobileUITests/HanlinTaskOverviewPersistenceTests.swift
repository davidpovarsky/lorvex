import Foundation
import UIKit
import XCTest

/// Real app path: only an explicit get_summary tool result may present the live overview.
/// The isolated provider fixture uses the original SDK and unchanged store.
/// The separate observer reads the owned simulator's original SQLite database.
@MainActor
final class HanlinTaskOverviewPersistenceTests: XCTestCase {
    private enum Failure: Error { case condition(String) }
    private struct TaskIdentity {
        let id: String
        let title: String
        var json: [String: String] { ["id": id, "title": title] }
    }
    private var artifacts = URL(fileURLWithPath: "/")
    private var receipt: [String: Any] = [:]
    private var checks: [String] = []
    private var tasks: [TaskIdentity] = []

    func testLiveDashboardBucketsAndCanonicalEditsPersistAcrossColdRelaunch() throws {
        continueAfterFailure = false
        try configure()
        let app = XCUIApplication(bundleIdentifier: "com.itorah.lorvex")
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["LORVEX_CLOUD_SYNC"] = "off"
        app.launchEnvironment["LORVEX_HANLIN_WORKSPACE_ACCEPTANCE"] = "1"
        app.launchEnvironment["LORVEX_HANLIN_SUMMARY_ACCEPTANCE"] = "1"
        defer { app.terminate() }
        do {
            try exercise(app)
            receipt["passed"] = true
            receipt["finishedAt"] = Date().timeIntervalSince1970
            try persist()
        } catch {
            try? capture(app, "failure-dashboard-native-state")
            receipt["failure"] = String(describing: error)
            try persist()
            throw error
        }
    }

    private func configure() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["LORVEX_DASHBOARD_FRESH_SIMULATOR"] == "1",
              let source = environment["LORVEX_DASHBOARD_SOURCE"],
              source.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil,
              let simulator = environment["LORVEX_DASHBOARD_SIMULATOR"],
              UUID(uuidString: simulator) != nil,
              let root = environment["LORVEX_DASHBOARD_ARTIFACTS"], root.hasPrefix("/"),
              environment["LORVEX_DASHBOARD_LANGUAGE"] == "en",
              environment["LORVEX_DASHBOARD_DEVICE_FAMILY"] == "phone" else {
            throw Failure.condition("The exact source, fresh owned phone EN simulator and evidence path are required.")
        }
        try require(UIDevice.current.userInterfaceIdiom == .phone, "This allocation is one actual phone profile.")
        if let actual = environment["SIMULATOR_UDID"] {
            try require(actual.caseInsensitiveCompare(simulator) == .orderedSame, "The owned simulator must match.")
        }
        artifacts = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent("dashboard-phone-en", isDirectory: true)
        try require(!FileManager.default.fileExists(atPath: artifacts.path), "Evidence must start in a fresh directory.")
        try FileManager.default.createDirectory(at: artifacts, withIntermediateDirectories: true)
        receipt = [
            "schemaVersion": 1, "sourceSHA": source, "simulator": simulator,
            "language": "en", "deviceFamily": "phone",
            "scope": "live_hanlin_dashboard_original_tasks_native_actions_and_cold_relaunch",
            "demoSeed": false, "inMemoryStore": false, "personalAccount": false,
            "aiRequestSent": true, "externalProviderRequest": false,
            "providerFixture": "real SDK get_summary, isolated simulator transport",
            "taskMutationRoute": "original_ui_actions",
            "chartInteraction": "accessible_typed_bucket_selection",
            "chartCoordinateGestureClaim": false, "richEditorEditClaim": false,
            "systemVersion": UIDevice.current.systemVersion,
            "startedAt": Date().timeIntervalSince1970, "passed": false
        ]
        try persist()
        XCUIDevice.shared.orientation = .portrait
    }

    private func exercise(_ app: XCUIApplication) throws {
        app.launch()
        try openAssistant(app)
        try require(!element("hanlin.dashboard", in: app).exists,
                    "A fresh assistant must not display a task overview before a tool request.")
        try require(!app.buttons["hanlin.workspace.open"].exists, "No duplicate workspace toolbar.")
        try checked("noUnsolicitedDashboard")
        let editor = app.textViews["hanlin-chat-input"]
        try require(editor.waitForExistence(timeout: 10), "Original composer required.")
        editor.tap()
        editor.typeText("Show a live task summary.")
        try tapButton("hanlin.composer.send", in: app, timeout: 10)
        try waitForDashboard(app)
        try require(element("hanlin.dashboard.empty", in: app).waitForExistence(timeout: 10),
                    "A fresh real store must show the live overview's empty state.")
        try requireSample(0, app: app)
        try checked("liveDashboardAvailableAfterActualGetSummary")
        try capture(app, "01-live-empty-dashboard")

        let token = String(UUID().uuidString.prefix(8))
        for letter in ["A", "B"] {
            let task = try createTask("Dashboard acceptance \(letter) \(token)", in: app)
            tasks.append(task)
            receipt["tasks"] = tasks.map(\.json)
            try persist() // Retain each actual ID before any later action or assertion.
        }
        try require(Set(tasks.map(\.id)).count == 2, "Two distinct canonical task IDs are required.")
        try requireRows(tasks, in: app)
        try requireSample(2, app: app)
        let created = try checkpoint("created")
        try checked("dashboardCreationPersistsTwoCanonicalTasks")
        try reveal(element("hanlin.dashboard.chart", in: app), in: app)
        try capture(app, "02-live-chart-and-created-tasks")

        try selectBucket("status.open", in: app)
        try requireRows(tasks, in: app)
        try selectBucket("status.completed", in: app)
        try requireRows([], in: app)
        try selectBucket("status.open", in: app)
        try requireRows(tasks, in: app)
        let buckets = try checkpoint("buckets")
        try sameDatabase(created, buckets)
        try checked("statusBucketsSelectCanonicalIDsWithoutWrites")

        try editPriorityOfFirstTask(app)
        try chooseBreakdown("Priority", in: app)
        try selectBucket("priority.P1", in: app)
        try requireRows([tasks[0]], in: app)
        let edited = try checkpoint("priority-edited")
        try require(taskState(tasks[0].id, in: edited)["priority"] as? Int == 1,
                    "The original field editor must persist high priority on this exact task.")
        try require(taskState(tasks[1].id, in: edited)["priority"] as? Int == 2,
                    "The independent control task must retain normal priority.")
        try checked("originalPriorityEditRefreshesTypedBucket")
        try capture(app, "03-priority-bucket-canonical-task")

        try changeStatus(tasks[0], expectedAction: "Complete", in: app)
        try waitForAction(tasks[0], label: "Reopen", in: app)
        try chooseBreakdown("Status", in: app)
        try selectBucket("status.completed", in: app)
        try requireRows([tasks[0]], in: app)
        let completed = try checkpoint("completed")
        try checked("dashboardCompletionWritesCanonicalTaskAndOutbox")
        try capture(app, "04-completed-bucket")

        try refresh(app)
        try requireRows([tasks[0]], in: app)
        try requireSample(2, app: app)
        let refreshed = try checkpoint("refreshed")
        try sameDatabase(completed, refreshed)
        try checked("manualRefreshRetainsCanonicalStateWithoutWrites")

        app.terminate()
        try require(app.wait(for: .notRunning, timeout: 10), "Cold relaunch requires actual process termination.")
        app.launch()
        try openAssistant(app)
        try waitForDashboard(app)
        try requireSample(2, app: app)
        try selectBucket("status.completed", in: app)
        try requireRows([tasks[0]], in: app)
        try waitForAction(tasks[0], label: "Reopen", in: app)
        try openTask(tasks[0], in: app)
        try require(app.buttons["task.detail.reopen"].waitForExistence(timeout: 10),
                    "The original task detail must reflect the persisted completion.")
        let priority = app.buttons["task.detail.row.priority"]
        try require(priority.waitForExistence(timeout: 10) && priority.label.contains("High"),
                    "The original detail must retain the exact high-priority edit.")
        try tapButton("hanlin.dashboard.detail.close", in: app)
        let reopened = try checkpoint("cold-reopened")
        try sameDatabase(completed, reopened)
        try checked("coldRelaunchAndOriginalDetailRetainSameTaskIDs")
        try capture(app, "05-cold-reopened-dashboard")

        try changeStatus(tasks[0], expectedAction: "Reopen", in: app)
        try requireRows([], in: app)
        try selectBucket("status.open", in: app)
        try requireRows(tasks, in: app)
        try waitForAction(tasks[0], label: "Complete", in: app)
        let taskReopened = try checkpoint("task-reopened")
        try checked("dashboardReopenWritesSameCanonicalTask")
        try refresh(app)
        try requireRows(tasks, in: app)
        let final = try checkpoint("final-refresh")
        try sameDatabase(taskReopened, final)
        try checked("finalRefreshPreservesBothTasksAndControl")
        try capture(app, "06-reopened-open-tasks")
    }

    private func openAssistant(_ app: XCUIApplication) throws {
        let skip = app.buttons["setup.firstTask.skip"]
        if skip.waitForExistence(timeout: 5) {
            try require(skip.isEnabled && skip.isHittable, "The original welcome Skip must be touchable.")
            skip.tap()
            try require(skip.waitForNonExistence(timeout: 10), "Normal onboarding must finish.")
            receipt["welcomeSkippedThroughUI"] = true
            try persist()
        }
        try tapButton("hanlin-launcher-floating", in: app, timeout: 20)
        let cancel = app.buttons["hanlin.model.cancel"]
        if cancel.waitForExistence(timeout: 3) {
            try require(cancel.isEnabled && cancel.isHittable, "Original model settings Cancel must be touchable.")
            cancel.tap()
            try require(cancel.waitForNonExistence(timeout: 10), "Original settings dismissal must finish.")
            receipt["modelSettingsCancelledThroughUI"] = true
            try persist()
        }
        try require(app.textViews["hanlin-chat-input"].waitForExistence(timeout: 10),
                    "Original chat composer must mount.")
    }

    private func waitForDashboard(_ app: XCUIApplication) throws {
        try require(element("hanlin.dashboard", in: app).waitForExistence(timeout: 30),
                    "The actual successful get_summary result must present the Store-backed overview.")
        try until("The live overview must finish loading without a rendered error.") {
            element("hanlin.dashboard.sample", in: app).exists
                && app.buttons["hanlin.dashboard.refresh"].isEnabled
                && !element("hanlin.dashboard.error", in: app).exists
        }
        try require(app.frame.height > app.frame.width, "The actual phone must remain in portrait.")
        receipt["appFrame"] = NSCoder.string(for: app.frame)
        try persist()
    }

    private func createTask(_ title: String, in app: XCUIApplication) throws -> TaskIdentity {
        try reveal(app.buttons["hanlin.dashboard.create"], in: app)
        try tapButton("hanlin.dashboard.create", in: app)
        let field = app.textFields["lorvex.visual.create.title"]
        try require(field.waitForExistence(timeout: 10) && field.isHittable, "The original create sheet must open.")
        field.tap()
        field.typeText(title)
        try require(waitForNativeCreateSaveReadiness(app, title: title), "Original Create/Save readiness must hold.")
        try tapButton("lorvex.visual.create.save", in: app)
        try require(field.waitForNonExistence(timeout: 10), "The original create save must finish.")
        let matches = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'hanlin.dashboard.open.' AND label CONTAINS %@", title))
        try require(matches.firstMatch.waitForExistence(timeout: 15), "The saved real task must appear in chat.")
        let ids = Set(matches.allElementsBoundByIndex.map(\.identifier))
        try require(ids.count == 1, "A unique fixture title must identify exactly one canonical task.")
        guard let identifier = ids.first else { throw Failure.condition("Missing original task ID.") }
        let id = String(identifier.dropFirst("hanlin.dashboard.open.".count))
        try require(!id.isEmpty, "The original task ID cannot be empty.")
        return TaskIdentity(id: id, title: title)
    }

    private func editPriorityOfFirstTask(_ app: XCUIApplication) throws {
        try openTask(tasks[0], in: app)
        // Normal priority is intentionally in Add Detail, not an existing row.
        try tapButton("task.detail.add", in: app)
        try tapButton("Priority", in: app)
        let high = app.buttons["High priority"].firstMatch
        try require(high.waitForExistence(timeout: 10) && high.isHittable,
                    "The original inline priority choice must be available.")
        high.tap()
        try tapButton("task.field.done", in: app)
        try require(app.buttons["task.field.done"].waitForNonExistence(timeout: 10), "The field save must finish.")
        let row = app.buttons["task.detail.row.priority"]
        try require(row.waitForExistence(timeout: 10) && row.label.contains("High"),
                    "The original detail must immediately show the persisted priority.")
        try tapButton("hanlin.dashboard.detail.close", in: app)
        try require(app.staticTexts["task.detail.title"].waitForNonExistence(timeout: 10),
                    "The canonical editor must close back to the live dashboard.")
    }

    private func openTask(_ task: TaskIdentity, in app: XCUIApplication) throws {
        let button = app.buttons["hanlin.dashboard.open." + task.id]
        try reveal(button, in: app)
        try require(button.label.contains(task.title), "The action must target the same canonical task title.")
        button.tap()
        let title = app.staticTexts["task.detail.title"]
        try require(title.waitForExistence(timeout: 10) && title.label == task.title,
                    "The original route must open the exact selected task.")
    }

    private func chooseBreakdown(_ label: String, in app: XCUIApplication) throws {
        let picker = app.segmentedControls["hanlin.dashboard.breakdown"]
        try reveal(picker, in: app)
        let choice = picker.buttons[label]
        try require(choice.exists && choice.isHittable, "The actual typed breakdown choice must be visible.")
        choice.tap()
        try until("The chosen breakdown must become selected.") { choice.isSelected }
    }

    private func selectBucket(_ id: String, in app: XCUIApplication) throws {
        let identifier = "hanlin.dashboard.bucket." + id
        let button = app.buttons[identifier]
        try require(button.waitForExistence(timeout: 10), "The exact domain bucket must exist.")
        let strips = app.scrollViews.containing(.button, identifier: identifier)
            .allElementsBoundByIndex.filter { !$0.frame.isEmpty }
        guard let strip = strips.min(by: { $0.frame.height < $1.frame.height }) else {
            throw Failure.condition("The native horizontal bucket strip is missing.")
        }
        try reveal(strip, in: app)
        for _ in 0..<6 {
            let visible = strip.frame.intersection(transcriptViewport(in: app))
            if !button.frame.isEmpty && visible.contains(button.frame) && button.isHittable { break }
            if button.frame.midX < visible.midX { strip.swipeRight() } else { strip.swipeLeft() }
        }
        try require(button.isHittable && strip.frame.intersection(transcriptViewport(in: app)).contains(button.frame),
                    "The native bucket must be visible before its accessibility button is tapped.")
        button.tap()
        try until("The exact domain bucket must become selected.") { button.isSelected }
    }

    private func requireRows(_ expected: [TaskIdentity], in app: XCUIApplication) throws {
        if expected.isEmpty {
            try until("The selected empty bucket must contain no task actions.") {
                element("hanlin.dashboard.empty", in: app).exists && dashboardRows(in: app).isEmpty
            }
            return
        }
        try until("The filtered rows must retain the exact canonical IDs.") {
            Set(dashboardRows(in: app).map(\.identifier))
                == Set(expected.map { "hanlin.dashboard.open." + $0.id })
        }
        for task in expected {
            let row = app.buttons["hanlin.dashboard.open." + task.id]
            try reveal(row, in: app)
            try require(row.label.contains(task.title), "Filtered task identity must retain its original title.")
        }
    }

    private func dashboardRows(in app: XCUIApplication) -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hanlin.dashboard.open.'"))
            .allElementsBoundByIndex
    }

    private func requireSample(_ count: Int, app: XCUIApplication) throws {
        let sample = element("hanlin.dashboard.sample", in: app)
        try until("The bounded original query must report the actual sample and total.") {
            sample.exists && sample.label == "Tasks shown: \(count) of \(count)"
                && !element("hanlin.dashboard.partial", in: app).exists
        }
    }

    private func changeStatus(_ task: TaskIdentity, expectedAction: String, in app: XCUIApplication) throws {
        try waitForAction(task, label: expectedAction, in: app)
        let toggle = app.buttons["hanlin.dashboard.toggle." + task.id]
        try reveal(toggle, in: app)
        try require(toggle.value as? String == task.title, "The status action must name the same canonical task.")
        toggle.tap()
    }

    private func waitForAction(_ task: TaskIdentity, label: String, in app: XCUIApplication) throws {
        let toggle = app.buttons["hanlin.dashboard.toggle." + task.id]
        try until("The canonical status action must finish and expose \(label).") {
            toggle.exists && toggle.isEnabled && toggle.label == label
        }
    }

    private func refresh(_ app: XCUIApplication) throws {
        try reveal(app.buttons["hanlin.dashboard.refresh"], in: app)
        try tapButton("hanlin.dashboard.refresh", in: app)
        try until("The live refresh must finish without an error.") {
            app.buttons["hanlin.dashboard.refresh"].isEnabled
                && !element("hanlin.dashboard.error", in: app).exists
        }
    }

    private func checkpoint(_ phase: String) throws -> [String: Any] {
        let nonce = UUID().uuidString
        let request = artifacts.appendingPathComponent("database-\(phase).request.json")
        let acknowledgment = artifacts.appendingPathComponent("database-\(phase).ack.json")
        try require(!FileManager.default.fileExists(atPath: request.path)
                    && !FileManager.default.fileExists(atPath: acknowledgment.path), "Checkpoints must be fresh.")
        let payload: [String: Any] = [
            "schemaVersion": 1, "phase": phase, "nonce": nonce,
            "sourceSHA": receipt["sourceSHA"]!, "simulator": receipt["simulator"]!,
            "taskIDs": tasks.map(\.id).sorted(), "tasks": tasks.map(\.json),
            "editedTaskID": tasks[0].id, "controlTaskID": tasks[1].id,
            "tables": ["tasks", "sync_outbox", "ai_changelog", "local_counters"], "readOnlyRequired": true
        ]
        try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            .write(to: request, options: .atomic)
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline && !FileManager.default.fileExists(atPath: acknowledgment.path) {
            Thread.sleep(forTimeInterval: 0.2)
        }
        try require(FileManager.default.fileExists(atPath: acknowledgment.path), "The original SQLite read must finish.")
        guard let ack = try JSONSerialization.jsonObject(with: Data(contentsOf: acknowledgment)) as? [String: Any] else {
            throw Failure.condition("Invalid read-only checkpoint acknowledgment.")
        }
        try require(ack["schemaVersion"] as? Int == 1 && ack["phase"] as? String == phase
                    && ack["nonce"] as? String == nonce
                    && ack["sourceSHA"] as? String == receipt["sourceSHA"] as? String
                    && ack["simulator"] as? String == receipt["simulator"] as? String
                    && ack["captureComplete"] as? Bool == true && ack["readOnly"] as? Bool == true
                    && ack["transitionVerified"] as? Bool == true && ack["sqlWrites"] as? Int == 0,
                    "The real read must bind exact source, simulator, phase, nonce and transition.")
        try require(ack["taskIDs"] as? [String] == tasks.map(\.id).sorted(), "SQLite must hold exactly the UI-created IDs.")
        for key in databaseHashes {
            guard let digest = ack[key] as? String else { throw Failure.condition("Missing database digest: \(key).") }
            try require(digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil, "Invalid database digest.")
        }
        receipt["checkpoint-\(phase)"] = ack
        try persist()
        return ack
    }

    private var databaseHashes: [String] {
        ["schemaSHA256", "taskRowsSHA256", "outboxRowsSHA256", "relationRowsSHA256",
         "auditRowsSHA256", "localSequenceSHA256"]
    }

    private func taskState(_ id: String, in snapshot: [String: Any]) -> [String: Any] {
        (snapshot["taskStates"] as? [String: [String: Any]])?[id] ?? [:]
    }

    private func sameDatabase(_ left: [String: Any], _ right: [String: Any]) throws {
        for key in databaseHashes {
            try require(left[key] as? String == right[key] as? String, "A read-only interaction changed \(key).")
        }
    }

    private func transcriptViewport(in app: XCUIApplication) -> CGRect {
        let transcript = element("hanlin.transcript", in: app)
        var visible = transcript.frame.intersection(app.frame).insetBy(dx: 2, dy: 4)
        let editor = app.textViews["hanlin-chat-input"]
        if editor.exists && !editor.frame.isEmpty && editor.frame.intersects(visible) {
            visible.size.height = max(0, min(visible.maxY, editor.frame.minY) - visible.minY)
        }
        return visible
    }

    private func reveal(_ target: XCUIElement, in app: XCUIApplication) throws {
        let transcript = element("hanlin.transcript", in: app)
        try require(transcript.waitForExistence(timeout: 10), "The original chat transcript must exist.")
        for _ in 0..<10 {
            let visible = transcriptViewport(in: app)
            if target.exists && !target.frame.isEmpty && visible.contains(target.frame) && target.isHittable { return }
            if target.exists && !target.frame.isEmpty && target.frame.midY < visible.midY {
                transcript.swipeDown()
            } else { transcript.swipeUp() }
        }
        throw Failure.condition("The native dashboard control is not visible after bounded scrolling: \(target.identifier).")
    }

    private func tapButton(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 10) throws {
        let button = app.buttons[id].firstMatch
        try require(button.waitForExistence(timeout: timeout) && button.isEnabled && button.isHittable,
                    "The original native action must be enabled and touchable: \(id).")
        button.tap()
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func until(_ message: String, _ condition: () -> Bool) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        throw Failure.condition(message)
    }

    private func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure.condition(message) }
    }

    private func checked(_ name: String) throws {
        checks.append(name)
        receipt["checks"] = checks
        try persist()
    }

    private func persist() throws {
        try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
            .write(to: artifacts.appendingPathComponent("dashboard-persistence.json"), options: .atomic)
    }

    private func capture(_ app: XCUIApplication, _ name: String) throws {
        let png = artifacts.appendingPathComponent(name + ".png")
        let ax = artifacts.appendingPathComponent(name + ".accessibility.txt")
        try require(!FileManager.default.fileExists(atPath: png.path)
                    && !FileManager.default.fileExists(atPath: ax.path), "Original captures must not be overwritten.")
        let shot = XCUIScreen.main.screenshot()
        try shot.pngRepresentation.write(to: png, options: .atomic)
        try app.debugDescription.write(to: ax, atomically: true, encoding: .utf8)
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

  // Original Lorvex Create/Save geometry contract (same five-second budget).
  private struct NativeCreateSaveGeometry: Equatable {
    let scopePath: [Int]
    let scopeType: XCUIElement.ElementType
    let scope: CGRect
    let save: CGRect
    let title: CGRect
    let windowPath: [Int]
    let window: CGRect
    let keyboards: [CGRect]
  }

  // Diagnostic values only: no live element reads or formatting while recording.
  private struct NativeCreateSaveTrace {
    let round: Int
    let previous: NativeCreateSaveGeometry?
    let stableSinceBefore: TimeInterval?
    var stage = "appSnapshot"
    var appSnapshotStartedAt: TimeInterval?
    var appSnapshotFinishedAt: TimeInterval?
    var hittabilityStartedAt: TimeInterval?
    var freshSaveStartedAt: TimeInterval?
    var freshSaveFinishedAt: TimeInterval?
    var expectedSaveFrame: CGRect?
    var freshSave: (any XCUIElementSnapshot)?
    var returned: NativeCreateSaveGeometry?
    var observedAt: TimeInterval?
    var stableSinceAfter: TimeInterval?
    var error: (any Error)?
  }

  @MainActor
  private func nativeCreateSaveGeometry(
    _ app: XCUIApplication, title: String, trace: inout NativeCreateSaveTrace
  ) throws -> NativeCreateSaveGeometry? {
    let titleID = "lorvex.visual.create.title"
    let saveID = "lorvex.visual.create.save"
    // Like the existing workspace checks, use one coherent, fresh AX tree.
    // Native SwiftUI modal ancestors can be Other; derive the controls' actual
    // lowest common ancestor instead of requiring a modal role or Cancel ID.
    typealias Entry = (
      node: any XCUIElementSnapshot, path: [Int],
      windowPath: [Int]?, windowFrame: CGRect?
    )
    trace.appSnapshotStartedAt = ProcessInfo.processInfo.systemUptime
    let snapshot = try app.snapshot()
    trace.appSnapshotFinishedAt = ProcessInfo.processInfo.systemUptime
    var pending: [Entry] = [(snapshot, [], nil, nil)]
    var nodes: [Entry] = []
    var titles: [Entry] = []
    var saves: [Entry] = []
    var keyboardFrames: [CGRect] = []
    while var entry = pending.popLast() {
      let node = entry.node
      if node.elementType == .window {
        entry.windowPath = entry.path
        entry.windowFrame = node.frame
      }
      nodes.append(entry)
      if node.elementType == .textField && node.identifier == titleID { titles.append(entry) }
      if node.elementType == .button && node.identifier == saveID { saves.append(entry) }
      if node.elementType == .keyboard { keyboardFrames.append(node.frame) }
      for (index, child) in node.children.enumerated() {
        pending.append((child, entry.path + [index], entry.windowPath, entry.windowFrame))
      }
    }
    trace.stage = "uniqueControls"
    guard titles.count == 1, saves.count == 1 else { return nil }
    let field = titles[0]
    let save = saves[0]
    trace.stage = "titleAndWindow"
    guard let windowPath = save.windowPath, let window = save.windowFrame,
      field.windowPath == windowPath, field.windowFrame == window,
      field.node.value as? String == title, save.node.isEnabled
    else { return nil }
    var scopePath: [Int] = []
    for (left, right) in zip(field.path, save.path) {
      if left != right { break }
      scopePath.append(left)
    }
    trace.stage = "scope"
    guard scopePath.starts(with: windowPath), scopePath.count > windowPath.count,
      scopePath.count < field.path.count, scopePath.count < save.path.count,
      let scopeNode = nodes.first(where: { $0.path == scopePath }),
      scopeNode.node.elementType != .application, scopeNode.node.elementType != .window
    else { return nil }
    let scope = scopeNode.node.frame
    let frames = [scope, window, field.node.frame, save.node.frame]
    trace.expectedSaveFrame = frames[3]
    trace.stage = "containedFrames"
    guard (frames + keyboardFrames).allSatisfy({ frame in
      frame.minX.isFinite && frame.minY.isFinite && frame.maxX.isFinite
        && frame.maxY.isFinite && frame.width.isFinite && frame.height.isFinite
    }), frames.allSatisfy({ !$0.isNull && !$0.isEmpty }),
      window.contains(scope), scope.contains(field.node.frame), scope.contains(save.node.frame)
    else { return nil }
    let visibleKeyboards = keyboardFrames.filter {
      let visible = $0.intersection(window)
      return !visible.isNull && !visible.isEmpty
    }.sorted {
      [$0.minY, $0.minX, $0.width, $0.height].lexicographicallyPrecedes(
        [$1.minY, $1.minX, $1.width, $1.height])
    }
    trace.stage = "keyboardDoesNotCoverSave"
    guard !visibleKeyboards.contains(where: { $0.intersects(save.node.frame) }) else { return nil }
    let liveSave = app.buttons[saveID]
    trace.stage = "hittability"
    trace.hittabilityStartedAt = ProcessInfo.processInfo.systemUptime
    guard liveSave.isHittable else { return nil }
    trace.stage = "freshSaveSnapshot"
    trace.freshSaveStartedAt = ProcessInfo.processInfo.systemUptime
    let freshSave = try liveSave.snapshot()
    trace.freshSaveFinishedAt = ProcessInfo.processInfo.systemUptime
    trace.freshSave = freshSave
    trace.stage = "freshSaveGuard"
    guard freshSave.elementType == .button, freshSave.identifier == saveID,
      freshSave.isEnabled, freshSave.frame == save.node.frame
    else { return nil }
    trace.stage = "returnedGeometry"
    return NativeCreateSaveGeometry(
      scopePath: scopePath, scopeType: scopeNode.node.elementType, scope: scope,
      save: save.node.frame, title: field.node.frame, windowPath: windowPath,
      window: window, keyboards: visibleKeyboards)
  }

  @MainActor
  private func waitForNativeCreateSaveReadiness(_ app: XCUIApplication, title: String) -> Bool {
    // One explicitly new pre-action budget. A changing frame resets only the
    // prior observation, never this deadline or any original 5/10-second wait.
    var traceRecords: [NativeCreateSaveTrace] = []
    traceRecords.reserveCapacity(16)
    var traceTotal = 0
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    var previous: NativeCreateSaveGeometry?
    var stableSince: TimeInterval?
    var lastState = "No unique, visible, enabled and hittable front create modal yet."
    while ProcessInfo.processInfo.systemUptime < deadline {
      traceTotal += 1
      var trace = NativeCreateSaveTrace(
        round: traceTotal, previous: previous, stableSinceBefore: stableSince)
      defer {
        trace.stableSinceAfter = stableSince
        if traceRecords.count == 16 { traceRecords.removeFirst() }
        traceRecords.append(trace)
      }
      do {
        let current = try nativeCreateSaveGeometry(app, title: title, trace: &trace)
        let observedAt = ProcessInfo.processInfo.systemUptime
        trace.returned = current
        trace.observedAt = observedAt
        guard observedAt < deadline else { break }
        if let current {
          // Observe a full second of unchanged qualifying state, not a fixed
          // sleep or just two reads of a transient keyboard-collapsed layout.
          if previous != current { stableSince = observedAt }
          previous = current
          if let stableSince, observedAt - stableSince >= 1 { return true }
          lastState = "Native create geometry has not stayed ready for one second: \(current)"
        } else {
          previous = nil
          stableSince = nil
          lastState = "The front modal, exact title, Save state or contained geometry is not ready."
        }
      } catch {
        trace.error = error
        previous = nil
        stableSince = nil
        lastState = "Native create snapshot unavailable: \(error)"
      }
      let remaining = deadline - ProcessInfo.processInfo.systemUptime
      if remaining <= 0 { break }
      // Keep this synchronous @MainActor path; no predicate callback or actor
      // assumption, no input action, and no separately resetting wait.
      RunLoop.current.run(until: Date(timeIntervalSinceNow: min(0.1, remaining)))
    }
    // Serialize only after failure is decided, before XCTFail can stop the method.
    func geometryText(_ geometry: NativeCreateSaveGeometry?) -> String {
      guard let geometry else { return "nil" }
      return "\(geometry); scopeTypeRaw=\(geometry.scopeType.rawValue)"
    }
    let traceLines = traceRecords.map { record -> String in
      let outcome: String
      if record.error != nil { outcome = "snapshotThrew" }
      else if let observedAt = record.observedAt, observedAt >= deadline { outcome = "lateSampleDiscarded" }
      else if record.returned == nil { outcome = "notReadyReset" }
      else if record.previous != record.returned { outcome = "geometryChangedReset" }
      else { outcome = "qualifyingStateUnchanged" }
      let fresh = record.freshSave.map { snapshot in
        "type=\(snapshot.elementType.rawValue) id=\(snapshot.identifier) enabled=\(snapshot.isEnabled) frame=\(snapshot.frame)"
      } ?? "nil"
      return "round=\(record.round) stage=\(record.stage) outcome=\(outcome)"
        + "\nappSnapshotStart=\(String(describing: record.appSnapshotStartedAt)) appSnapshotEnd=\(String(describing: record.appSnapshotFinishedAt)) hittabilityStart=\(String(describing: record.hittabilityStartedAt))"
        + "\nfreshSaveStart=\(String(describing: record.freshSaveStartedAt)) freshSaveEnd=\(String(describing: record.freshSaveFinishedAt)) observedAt=\(String(describing: record.observedAt))"
        + "\nexpectedSaveFrame=\(String(describing: record.expectedSaveFrame)) freshSave={\(fresh)}"
        + "\nprevious={\(geometryText(record.previous))} returned={\(geometryText(record.returned))}"
        + "\nstableSinceBefore=\(String(describing: record.stableSinceBefore)) stableSinceAfter=\(String(describing: record.stableSinceAfter)) error=\(String(describing: record.error))"
    }
    let traceHeader = "deadline=\(deadline) totalRounds=\(traceTotal) retained=\(traceRecords.count) discarded=\(traceTotal - traceRecords.count)"
    let attachment = XCTAttachment(string: ([traceHeader] + traceLines).joined(separator: "\n\n"))
    attachment.name = "native-create-save-readiness-failure-trace"
    attachment.lifetime = .keepAlways
    add(attachment)
    // The caller throws after this original diagnostic attachment so its outer
    // catch can preserve the native failure PNG and AX tree before XCTest ends.
    _ = lastState
    return false
  }

}
