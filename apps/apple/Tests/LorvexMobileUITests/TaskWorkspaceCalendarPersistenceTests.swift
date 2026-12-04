import Foundation
import UIKit
import XCTest

/// New Calendar entry points, ordinary on-disk tasks and real native interaction.
/// The separate controller only reads the owned simulator's original SQLite store.
@MainActor
final class TaskWorkspaceCalendarPersistenceTests: XCTestCase {
    private enum Failure: Error { case condition(String) }
    private struct TaskIdentity {
        let id: String
        let title: String
        var json: [String: String] { ["id": id, "title": title] }
    }

    private var hebrew = false
    private var family = ""
    private var artifacts = URL(fileURLWithPath: "/")
    private var receipt: [String: Any] = [:]
    private var checks: [String] = []
    private var tasks: [TaskIdentity] = []
    private var savedDetails: [String: [String: String]] = [:]
    private var expectedCalendar: [String: Any]?

    func testCalendarPlannedDueAndCompletionPersistAcrossColdRelaunch() throws {
        continueAfterFailure = false
        try configure()
        let app = XCUIApplication(bundleIdentifier: "com.itorah.lorvex")
        app.launchArguments = [
            "-AppleLanguages", hebrew ? "(he)" : "(en)",
            "-AppleLocale", hebrew ? "he_IL" : "en_US"
        ]
        app.launchEnvironment["LORVEX_CLOUD_SYNC"] = "off"
        defer { app.terminate() }
        do {
            try exercise(app)
            receipt["passed"] = true
            try persist()
        } catch {
            try? capture(app, "failure-calendar-native-state")
            receipt["failure"] = String(describing: error)
            try persist()
            throw error
        }
    }

    private func configure() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["LORVEX_CALENDAR_FRESH_SIMULATOR"] == "1",
              let source = environment["LORVEX_CALENDAR_SOURCE"],
              source.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil,
              let simulator = environment["LORVEX_CALENDAR_SIMULATOR"],
              UUID(uuidString: simulator) != nil,
              let root = environment["LORVEX_CALENDAR_ARTIFACTS"], root.hasPrefix("/"),
              let language = environment["LORVEX_CALENDAR_LANGUAGE"], ["en", "he"].contains(language),
              let requestedFamily = environment["LORVEX_CALENDAR_DEVICE_FAMILY"],
              ["phone", "tablet"].contains(requestedFamily) else {
            throw Failure.condition("Missing owned simulator, exact source, language, family or artifacts.")
        }
        family = requestedFamily
        hebrew = language == "he"
        let actualFamily = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
        try require(actualFamily == family, "The actual device must match the requested family.")
        if let actual = environment["SIMULATOR_UDID"] {
            try require(actual.caseInsensitiveCompare(simulator) == .orderedSame,
                        "The test runner must use the declared owned simulator.")
        }
        try prepareEvidence(root: root, source: source, simulator: simulator, language: language)
        XCUIDevice.shared.orientation = family == "tablet" ? .landscapeLeft : .portrait
    }

    private func prepareEvidence(root: String, source: String, simulator: String, language: String) throws {
        artifacts = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent("calendar-\(family)-\(language)", isDirectory: true)
        try require(!FileManager.default.fileExists(atPath: artifacts.path),
                    "Each configuration requires a new append-only evidence directory.")
        try FileManager.default.createDirectory(at: artifacts, withIntermediateDirectories: true)
        receipt = [
            "schemaVersion": 1, "sourceSHA": source, "simulator": simulator,
            "language": language, "deviceFamily": family,
            "scope": "new_lorvex_calendar_ordinary_tasks_native_actions_and_cold_relaunch",
            "demoSeed": false, "inMemoryStore": false, "personalAccount": false,
            "taskMutationRoute": "original_ui_actions", "plannedDateClaim": true,
            "dateCoverage": "nil_and_current_local_day_not_arbitrary_picker_or_time",
            "timeZone": TimeZone.current.identifier, "systemVersion": UIDevice.current.systemVersion,
            "startedAt": Date().timeIntervalSince1970, "passed": false
        ]
        try persist()
    }

    private func exercise(_ app: XCUIApplication) throws {
        app.launch()
        try openWorkspace(app)
        try createOrdinaryTasks(app)
        let seeded = try checkpoint("seeded")
        try checked("ordinaryTasksAndDueDatesPersisted")
        try enterCalendar(app)
        try verifyMonthAndAgenda(app)
        try capture(app, "01-month-real-agenda")
        let planned = try cancelThenSetPlannedDate(app, seeded: seeded)
        try cancelThenClearDueDate(app, baseline: planned)
        try completeCalendarTask(app)
        let committed = try checkpoint("completed")
        try checked("calendarActionsWriteCanonicalTasksAndOutbox")
        let selectedDay = try exercisePresentation(app)
        guard let selectedSeconds = Double(selectedDay.dropFirst("task-workspace.calendar.day.".count)) else {
            throw Failure.condition("Missing selected Calendar date.")
        }
        expectedCalendar = ["displayMode": "calendar", "span": "week",
                            "visibleDate": selectedSeconds, "selectedDate": selectedSeconds]
        let presentation = try checkpoint("presentation")
        try sameDatabase(committed, presentation)
        try checked("calendarNavigationDoesNotWriteTasks")
        try capture(app, "05-week-empty-day-before-relaunch")
        try coldRelaunch(app)
        try openWorkspace(app)
        try tapMode("timeline", in: app)
        try verifyRetainedCalendar(selectedDay: selectedDay, in: app)
        let reopened = try checkpoint("reopened")
        try sameDatabase(committed, reopened)
        try checked("calendarPreferencesAndCanonicalWritesSurviveColdRelaunch")
        try capture(app, "06-calendar-after-cold-relaunch")
        try verifyReopenedCanonicalTasks(app)
        receipt["finishedAt"] = Date().timeIntervalSince1970
    }

    private func createOrdinaryTasks(_ app: XCUIApplication) throws {
        try tapMode("table", in: app)
        receipt["expectedLogicalDay"] = logicalToday()
        let token = String(UUID().uuidString.prefix(8))
        for letter in ["A", "B", "C"] {
            let title = hebrew ? "בדיקת לוח שנה \(letter) \(token)" : "Calendar acceptance \(letter) \(token)"
            let task = try createTask(title, in: app)
            tasks.append(task)
            receipt["tasks"] = tasks.map(\.json)
            try persist()
            try changeDatePresence(true, action: app.buttons["task-workspace.date.\(task.id)"],
                                   save: true, in: app)
            try require(logicalToday() == receipt["expectedLogicalDay"] as? String,
                        "The current-day fixture must not cross a local midnight while seeding.")
        }
        try require(Set(tasks.map(\.id)).count == 3, "Three distinct canonical task IDs are required.")
        receipt["tasks"] = tasks.map(\.json)
        try persist()
    }

    private func createTask(_ title: String, in app: XCUIApplication) throws -> TaskIdentity {
        try tapButton("task-workspace.create", in: app)
        let field = app.textFields["lorvex.visual.create.title"]
        try require(field.waitForExistence(timeout: 10) && field.isHittable,
                    "The canonical create editor must be available.")
        field.tap()
        field.typeText(title)
        try require(waitForNativeCreateSaveReadiness(app, title: title),
                    "The original native Create/Save readiness contract must hold.")
        try tapButton("lorvex.visual.create.save", in: app)
        try require(field.waitForNonExistence(timeout: 10), "The original editor save must finish.")
        let matches = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'task-workspace.open.' AND label == %@", title))
        try require(matches.firstMatch.waitForExistence(timeout: 15),
                    "The actual saved task must appear in the canonical table.")
        let identifiers = Set(matches.allElementsBoundByIndex.map(\.identifier))
        try require(identifiers.count == 1, "The title must resolve to one real task ID.")
        guard let identifier = identifiers.first else { throw Failure.condition("Missing task ID.") }
        let id = String(identifier.dropFirst("task-workspace.open.".count))
        try require(!id.isEmpty, "The original task ID must not be empty.")
        return TaskIdentity(id: id, title: title)
    }

    private func openWorkspace(_ app: XCUIApplication) throws {
        let skip = app.buttons["setup.firstTask.skip"]
        if skip.waitForExistence(timeout: 5) {
            try require(skip.isHittable && skip.isEnabled, "The original welcome Skip must be touchable.")
            skip.tap()
            try require(skip.waitForNonExistence(timeout: 10), "Normal welcome dismissal must finish.")
            receipt["welcomeSkippedThroughUI"] = true
        }
        let tab = app.tabBars.buttons[hebrew ? "משימות" : "Tasks"].firstMatch
        if tab.waitForExistence(timeout: 15) {
            try require(tab.isHittable, "The actual Tasks tab must be visible.")
            tab.tap()
        } else {
            let adaptive = app.buttons[hebrew ? "משימות" : "Tasks"].firstMatch
            try require(adaptive.waitForExistence(timeout: 10) && adaptive.isHittable,
                        "The adaptive Tasks destination must be available.")
            adaptive.tap()
        }
        try tapButton("lorvex.visual.open", in: app)
        try require(element("task-workspace", in: app).waitForExistence(timeout: 15),
                    "The original shared workspace must open.")
        let frame = app.frame
        try require(family == "tablet" ? frame.width > frame.height : frame.height > frame.width,
                    "Actual app geometry must match tablet landscape or phone portrait.")
        receipt["appFrame"] = NSCoder.string(for: frame)
    }

    private func enterCalendar(_ app: XCUIApplication) throws {
        try tapMode("timeline", in: app)
        let choice = planningChoice(calendar: true, in: app)
        try reveal(choice, in: app)
        if !choice.isSelected { choice.tap() }
        try require(choice.isSelected, "The actual Calendar segment must be selected.")
        try require(element("task-workspace.calendar.grid", in: app).waitForExistence(timeout: 10),
                    "The real Calendar grid must appear.")
        try tapButton("task-workspace.calendar.today", in: app)
    }

    private func verifyMonthAndAgenda(_ app: XCUIApplication) throws {
        try selectRange(week: false, in: app)
        let selected = try selectedDay(in: app)
        let day = element(selected, in: app)
        try require(!day.label.isEmpty && !String(describing: day.value ?? "").isEmpty,
                    "A real calendar day must expose its date and task count.")
        try require(day.frame.height >= 44, "Calendar days must have a usable native touch height.")
        receipt["initialSelectedDay"] = selected
        for task in tasks {
            let row = app.buttons["task-workspace.calendar.task.\(task.id)"]
            try reveal(row, in: app)
            try require(row.label.contains(task.title), "Each agenda row must retain its canonical task title.")
        }
        try checked("monthShowsSameCanonicalTaskIDs")
    }

    private func cancelThenSetPlannedDate(_ app: XCUIApplication, seeded: [String: Any]) throws -> [String: Any] {
        let task = tasks[1]
        try selectTask(task, in: app)
        let action = app.buttons["task-workspace.timeline.planned.\(task.id)"]
        try changeDatePresence(true, action: action, save: false, in: app)
        let cancelled = try checkpoint("planned-cancelled")
        try sameDatabase(seeded, cancelled)
        try checked("calendarPlannedDateCancelDoesNotWrite")
        try changeDatePresence(true, action: action, save: true, in: app)
        let planned = try checkpoint("planned-saved")
        try require(taskState(task.id, in: planned)["plannedDatePresent"] as? Bool == true,
                    "Calendar planned-date Save must persist the original task field.")
        try require(taskState(task.id, in: planned)["dueDatePresent"] as? Bool == true,
                    "Saving the planned date must preserve the independent due date.")
        try checked("calendarPlannedDateSavePreservesDueDate")
        try capture(app, "02-agenda-after-planned-save")
        try tapMode("table", in: app)
        savedDetails[task.id] = try inspectCanonicalDates(task, in: app)
        try enterCalendar(app)
        return planned
    }

    private func cancelThenClearDueDate(_ app: XCUIApplication, baseline: [String: Any]) throws {
        let task = tasks[0]
        try selectTask(task, in: app)
        let action = app.buttons["task-workspace.timeline.due.\(task.id)"]
        try changeDatePresence(false, action: action, save: false, in: app)
        let cancelled = try checkpoint("date-cancelled")
        try sameDatabase(baseline, cancelled)
        try checked("calendarDateCancelDoesNotWrite")
        try changeDatePresence(false, action: action, save: true, in: app)
        let cleared = try checkpoint("date-cleared")
        try require(taskState(task.id, in: cleared)["dueDatePresent"] as? Bool == false,
                    "The actual SQLite row must have no due date after Calendar Save.")
        try require(app.buttons["task-workspace.calendar.task.\(task.id)"].waitForNonExistence(timeout: 10),
                    "The cleared task must leave today's scheduled agenda.")
        for remaining in tasks.dropFirst() {
            try reveal(app.buttons["task-workspace.calendar.task.\(remaining.id)"], in: app)
        }
        try checked("calendarDateSaveUpdatesLiveAgenda")
        try capture(app, "03-agenda-after-due-save")
        try tapMode("table", in: app)
        try verifyCanonicalNoDate(task, in: app)
        try enterCalendar(app)
    }

    private func completeCalendarTask(_ app: XCUIApplication) throws {
        let task = tasks[1]
        try selectTask(task, in: app)
        let completion = app.buttons["task-workspace.complete.\(task.id)"]
        try reveal(completion, in: app)
        try require(completion.label == (hebrew ? "השלמת משימה" : "Complete task"),
                    "The Calendar inspector must initially expose the original Complete action.")
        completion.tap()
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label == %@", hebrew ? "פתיחת המשימה מחדש" : "Reopen task"), object: completion)
        try require(XCTWaiter.wait(for: [settled], timeout: 10) == .completed,
                    "The original completion action must publish the canonical completed state.")
        let agenda = app.buttons["task-workspace.calendar.task.\(task.id)"]
        try reveal(agenda, in: app)
        try require(agenda.label.contains(hebrew ? "הושלמה" : "Completed"),
                    "The Calendar agenda must expose the updated completion status accessibly.")
        try capture(app, "04-live-calendar-completion")
    }

    private func selectTask(_ task: TaskIdentity, in app: XCUIApplication) throws {
        let row = app.buttons["task-workspace.calendar.task.\(task.id)"]
        try reveal(row, in: app)
        row.tap()
        try require(element("task-workspace.timeline.detail.\(task.id)", in: app)
            .waitForExistence(timeout: 10), "Calendar selection must open the same-ID task inspector.")
        try require(app.buttons["task-workspace.open.\(task.id)"].exists,
                    "The Calendar inspector must retain the canonical task-editor action.")
    }

    private func changeDatePresence(_ wanted: Bool, action: XCUIElement,
                                    save: Bool, in app: XCUIApplication) throws {
        try reveal(action, in: app)
        action.tap()
        let row = app.switches["task-workspace.date.toggle"].firstMatch
        try require(row.waitForExistence(timeout: 10), "The original shared date editor must open.")
        let native = row.switches.firstMatch
        try require(native.waitForExistence(timeout: 5) && native.isEnabled &&
                    row.frame.contains(native.frame) && app.frame.contains(native.frame) && native.isHittable,
                    "The actual nested native switch must be contained, enabled and touchable.")
        let before = wanted ? "0" : "1"
        let after = wanted ? "1" : "0"
        try require(row.value as? String == before, "The date must begin in the opposite state.")
        // Original Lorvex tapDateSwitch targets the observed native descendant,
        // without assuming the switch's LTR/RTL side or injecting a value.
        native.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", after), object: row)
        try require(XCTWaiter.wait(for: [changed], timeout: 5) == .completed,
                    "The actual native date switch must change before Save or Cancel.")
        if wanted {
            try require(element("task-workspace.date.picker", in: app).exists,
                        "Enabling a date must expose the original date picker.")
        }
        try tapButton(save ? "task-workspace.date.save" : "task-workspace.date.cancel", in: app)
        try require(row.waitForNonExistence(timeout: 10), "The original date sheet must finish.")
    }

    private func exercisePresentation(_ app: XCUIApplication) throws -> String {
        try selectRange(week: true, in: app)
        let today = try selectedDay(in: app)
        try tapButton("task-workspace.calendar.next", in: app)
        let next = try selectedDay(in: app)
        try require(next != today, "Next week must move the actual selected calendar day.")
        try tapButton("task-workspace.calendar.previous", in: app)
        try require(try selectedDay(in: app) == today, "Previous week must return to the same day.")
        try selectRange(week: false, in: app)
        let days = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'task-workspace.calendar.day.'")).allElementsBoundByIndex
        guard let empty = days.first(where: { $0.identifier != today && $0.isHittable }) else {
            throw Failure.condition("The month grid must offer a visible day outside the tasks' day.")
        }
        let identifier = empty.identifier
        empty.tap()
        try require(try selectedDay(in: app) == identifier, "A native day tap must change selection.")
        try requireEmptyAgenda(app)
        try selectRange(week: true, in: app)
        try require(try selectedDay(in: app) == identifier, "Week mode must retain the selected day.")
        try tapMode("table", in: app)
        try tapMode("timeline", in: app)
        try verifyRetainedCalendar(selectedDay: identifier, in: app)
        receipt["retainedSelectedDay"] = identifier
        try checked("monthWeekDayAndNavigationRetainSelection")
        return identifier
    }

    private func verifyRetainedCalendar(selectedDay: String, in app: XCUIApplication) throws {
        let calendar = planningChoice(calendar: true, in: app)
        try reveal(calendar, in: app)
        try require(calendar.isSelected, "Calendar mode must restore without selecting it again.")
        let week = rangeChoice(week: true, in: app)
        try reveal(week, in: app)
        try require(week.isSelected, "Week mode must restore without selecting it again.")
        try require(try self.selectedDay(in: app) == selectedDay, "The exact selected day must restore.")
        try requireEmptyAgenda(app)
    }

    private func selectedDay(in app: XCUIApplication) throws -> String {
        let grid = element("task-workspace.calendar.grid", in: app)
        try reveal(grid, in: app, requireWholeFrame: false)
        let selected = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'task-workspace.calendar.day.'")).allElementsBoundByIndex
            .filter(\.isSelected)
        try require(selected.count == 1, "The real Calendar must expose exactly one selected day.")
        guard let day = selected.first else { throw Failure.condition("Missing selected calendar day.") }
        let prefix = "task-workspace.calendar.day."
        try require(Double(day.identifier.dropFirst(prefix.count))?.isFinite == true,
                    "The selected day must expose its actual stable date identity.")
        return day.identifier
    }

    private func requireEmptyAgenda(_ app: XCUIApplication) throws {
        let empty = app.staticTexts[hebrew ? "אין משימות ביום זה" : "No tasks on this day"]
        try reveal(empty, in: app)
        try require(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'task-workspace.calendar.task.'")).count == 0,
                    "The selected empty day must not expose a stale task agenda.")
    }

    private func selectRange(week: Bool, in app: XCUIApplication) throws {
        let choice = rangeChoice(week: week, in: app)
        try reveal(choice, in: app)
        if !choice.isSelected { choice.tap() }
        try require(choice.isSelected, "The requested Calendar range must actually be selected.")
    }

    private func planningChoice(calendar: Bool, in app: XCUIApplication) -> XCUIElement {
        element("task-workspace.timeline.display-mode", in: app).buttons[
            calendar ? (hebrew ? "לוח שנה" : "Calendar") : (hebrew ? "ציר זמן" : "Timeline")].firstMatch
    }

    private func rangeChoice(week: Bool, in app: XCUIApplication) -> XCUIElement {
        element("task-workspace.calendar.range", in: app).buttons[
            week ? (hebrew ? "שבוע" : "Week") : (hebrew ? "חודש" : "Month")].firstMatch
    }

    private func verifyReopenedCanonicalTasks(_ app: XCUIApplication) throws {
        try tapMode("table", in: app)
        try verifyCanonicalNoDate(tasks[0], in: app)
        let completed = app.buttons["task-workspace.complete.\(tasks[1].id)"]
        try reveal(completed, in: app)
        try require(completed.label == (hebrew ? "פתיחת המשימה מחדש" : "Reopen task"),
                    "The same completed task must survive process-cold reopen in the canonical table.")
        let control = app.buttons["task-workspace.complete.\(tasks[2].id)"]
        try reveal(control, in: app)
        try require(control.label == (hebrew ? "השלמת משימה" : "Complete task"),
                    "The untouched control task must remain incomplete.")
        try checked("reopenedCanonicalEditorAndTableMatchCalendarWrites")
        let actualDetails = try inspectCanonicalDates(tasks[1], in: app)
        try require(actualDetails == savedDetails[tasks[1].id],
                    "The original task detail must reload the same independent planned and due dates.")
        try capture(app, "07-reopened-canonical-table")
    }

    private func verifyCanonicalNoDate(_ task: TaskIdentity, in app: XCUIApplication) throws {
        let date = app.buttons["task-workspace.date.\(task.id)"]
        try reveal(date, in: app)
        try require(date.label == (hebrew ? "קביעת תאריך" : "Set date"),
                    "The same canonical row must show that its due date was cleared.")
        let detail = try inspectCanonicalDates(task, in: app)
        if let previous = savedDetails[task.id] {
            try require(detail == previous, "The cleared canonical date fields must survive cold reopen.")
        } else {
            savedDetails[task.id] = detail
        }
    }

    private func inspectCanonicalDates(_ task: TaskIdentity, in app: XCUIApplication) throws -> [String: String] {
        let open = app.buttons["task-workspace.open.\(task.id)"]
        try reveal(open, in: app)
        open.tap()
        let title = app.staticTexts["task.detail.title"]
        try require(title.waitForExistence(timeout: 10) && title.label == task.title,
                    "The canonical detail must load the exact Calendar task identity.")
        let due = app.buttons["task.detail.row.due"]
        let planned = app.buttons["task.detail.row.doOn"]
        try require(due.waitForExistence(timeout: 10) && planned.waitForExistence(timeout: 10) &&
                    !due.label.isEmpty && !planned.label.isEmpty,
                    "The original task detail must expose both canonical date fields.")
        let result = ["due": due.label, "planned": planned.label]
        try tapButton("lorvex.visual.detail.close", in: app)
        try require(title.waitForNonExistence(timeout: 10), "Canonical detail inspection must finish.")
        return result
    }

    private func logicalToday() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private func checkpoint(_ phase: String) throws -> [String: Any] {
        let nonce = UUID().uuidString
        let request = artifacts.appendingPathComponent("database-\(phase).request.json")
        let acknowledgment = artifacts.appendingPathComponent("database-\(phase).ack.json")
        try require(!FileManager.default.fileExists(atPath: request.path) &&
                    !FileManager.default.fileExists(atPath: acknowledgment.path), "Checkpoint files must be fresh.")
        var payload: [String: Any] = [
            "schemaVersion": 1, "phase": phase, "nonce": nonce,
            "sourceSHA": receipt["sourceSHA"]!, "simulator": receipt["simulator"]!,
            "taskIDs": tasks.map(\.id).sorted(), "tasks": tasks.map(\.json),
            "dateTaskID": tasks[0].id, "completionTaskID": tasks[1].id, "controlTaskID": tasks[2].id,
            "plannedTaskID": tasks[1].id, "expectedLogicalDay": receipt["expectedLogicalDay"]!,
            "timeZone": receipt["timeZone"]!,
            "tables": ["tasks", "sync_outbox", "ai_changelog", "local_counters"], "readOnlyRequired": true
        ]
        if let expectedCalendar { payload["expectedCalendar"] = expectedCalendar }
        try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            .write(to: request, options: .atomic)
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline && !FileManager.default.fileExists(atPath: acknowledgment.path) {
            Thread.sleep(forTimeInterval: 0.2)
        }
        try require(FileManager.default.fileExists(atPath: acknowledgment.path),
                    "The owned original SQLite reader must acknowledge each checkpoint within 60 seconds.")
        guard let ack = try JSONSerialization.jsonObject(with: Data(contentsOf: acknowledgment)) as? [String: Any] else {
            throw Failure.condition("Invalid checkpoint acknowledgment.")
        }
        try validateAcknowledgment(ack, phase: phase, nonce: nonce)
        receipt["checkpoint-\(phase)"] = ack
        try persist()
        return ack
    }

    private func validateAcknowledgment(_ ack: [String: Any], phase: String, nonce: String) throws {
        try require(ack["schemaVersion"] as? Int == 1 && ack["phase"] as? String == phase &&
                    ack["nonce"] as? String == nonce &&
                    ack["sourceSHA"] as? String == receipt["sourceSHA"] as? String &&
                    ack["simulator"] as? String == receipt["simulator"] as? String &&
                    ack["captureComplete"] as? Bool == true && ack["readOnly"] as? Bool == true &&
                    ack["transitionVerified"] as? Bool == true,
                    "The actual snapshot must bind the exact source, simulator, phase, nonce and transition.")
        try require(ack["taskIDs"] as? [String] == tasks.map(\.id).sorted(),
                    "The entire original tasks table must match the three UI-created IDs.")
        if expectedCalendar != nil {
            try require(ack["preferenceVerified"] as? Bool == true,
                        "The original persisted preference must match the selected Calendar state.")
        }
        for key in ["schemaSHA256", "taskRowsSHA256", "outboxRowsSHA256", "relationRowsSHA256", "auditRowsSHA256", "localSequenceSHA256"] {
            guard let digest = ack[key] as? String else { throw Failure.condition("Missing digest: \(key).") }
            try require(digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                        "Invalid actual SQLite snapshot digest.")
        }
    }

    private func taskState(_ id: String, in snapshot: [String: Any]) -> [String: Any] {
        (snapshot["taskStates"] as? [String: [String: Any]])?[id] ?? [:]
    }

    private func sameDatabase(_ lhs: [String: Any], _ rhs: [String: Any]) throws {
        for key in ["schemaSHA256", "taskRowsSHA256", "outboxRowsSHA256", "relationRowsSHA256", "auditRowsSHA256", "localSequenceSHA256"] {
            try require(lhs[key] as? String == rhs[key] as? String,
                        "Presentation or Cancel must not alter complete canonical \(key).")
        }
    }

    private func coldRelaunch(_ app: XCUIApplication) throws {
        app.terminate()
        try require(app.wait(for: .notRunning, timeout: 10), "Cold reopen requires actual process termination.")
        app.launch()
    }

    private func tapMode(_ mode: String, in app: XCUIApplication) throws {
        let identifier = "task-workspace.tab.\(mode)"
        let button = app.buttons[identifier].firstMatch
        try require(button.waitForExistence(timeout: 10), "The original presentation choice must exist.")
        let strips = app.scrollViews.containing(.button, identifier: identifier)
            .allElementsBoundByIndex.filter { !$0.frame.isEmpty }
        guard let strip = strips.min(by: { $0.frame.height < $1.frame.height }) else {
            throw Failure.condition("The actual horizontal presentation strip is missing.")
        }
        for _ in 0..<4 {
            let viewport = strip.frame.intersection(app.frame)
            if !button.frame.isEmpty && viewport.contains(button.frame) { break }
            if button.frame.midX > viewport.midX { strip.swipeLeft() } else { strip.swipeRight() }
        }
        try require(!button.frame.isEmpty && strip.frame.intersection(app.frame).contains(button.frame) &&
                    button.isHittable, "The actual presentation choice must be visible before tapping.")
        button.tap()
    }

    private func reveal(_ target: XCUIElement, in app: XCUIApplication,
                        requireWholeFrame: Bool = true) throws {
        for _ in 0..<10 {
            let viewport = visibleViewport(in: app).insetBy(dx: 2, dy: 4)
            if target.exists && !target.frame.isEmpty {
                let visible = requireWholeFrame ? viewport.contains(target.frame) : viewport.intersects(target.frame)
                if visible && target.isHittable { return }
            }
            let timeline = element("task-workspace.timeline", in: app)
            let table = element("task-workspace.table", in: app)
            let container = timeline.exists ? timeline : table
            try require(container.exists, "A real task container is required for bounded native scrolling.")
            if target.exists && !target.frame.isEmpty && target.frame.midY < viewport.midY {
                container.swipeDown()
            } else {
                container.swipeUp()
            }
        }
        throw Failure.condition("The actual native control is not visible after bounded scrolling: \(target.identifier).")
    }

    private func visibleViewport(in app: XCUIApplication) -> CGRect {
        var viewport = app.frame
        for bar in app.tabBars.allElementsBoundByIndex where bar.frame.intersects(viewport) {
            viewport.size.height = max(0, min(viewport.maxY, bar.frame.minY) - viewport.minY)
        }
        return viewport
    }

    private func tapButton(_ id: String, in app: XCUIApplication) throws {
        let button = app.buttons[id].firstMatch
        try require(button.waitForExistence(timeout: 10) && button.isEnabled && button.isHittable,
                    "The original native action must be enabled and touchable: \(id).")
        button.tap()
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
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
            .write(to: artifacts.appendingPathComponent("calendar-persistence.json"), options: .atomic)
    }

    private func capture(_ app: XCUIApplication, _ name: String) throws {
        let png = artifacts.appendingPathComponent(name + ".png")
        let ax = artifacts.appendingPathComponent(name + ".accessibility.txt")
        try require(!FileManager.default.fileExists(atPath: png.path) &&
                    !FileManager.default.fileExists(atPath: ax.path), "Original captures must not be overwritten.")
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
