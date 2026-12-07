import XCTest

/// Original Hanlin controls authored through the shipping UI, persisted by the
/// actual Lorvex store. Run all three methods on iPhone/iPad in English and Hebrew.
/// These supplement the historical Workspace → Matrix → Interaction gates.
final class RichContentIntegrationTests: XCTestCase {
  @MainActor
  func testTaskContentPersistsOriginalControlsAndPerformsCanonicalAction() throws {
    continueAfterFailure = false
    let language = try currentLanguage()
    let app = launch(language)
    let title = language.taskPrefix + String(UUID().uuidString.prefix(8))
    let taskID = try createAndOpen(title, app: app, language: language)
    reveal(app.buttons["task.richContent.edit"], app: app, withinTaskContent: true)
    app.buttons["task.richContent.edit"].tap()

    insertText(language.prose, app: app)
    insertRows("form", title: language.formTitle, label: language.fieldLabel, app: app)
    insertRows("checklist", title: language.checklistTitle, label: language.checklistItem, app: app)
    insertAction(language.completeAction, app: app)
    saveEditor(app)
    let prose = element("hanlin-rich-document", app: app).textViews.matching(
      NSPredicate(format: "label == %@", language.prose)).firstMatch
    XCTAssertTrue(prose.waitForExistence(timeout: 10))
    XCTAssertEqual(prose.label, language.prose)
    XCTAssertFalse(element("hanlin-openui-unsupported-component", app: app).exists)

    let field = richField(language.fieldLabel, app: app)
    reveal(field, app: app, withinTaskContent: true)
    field.tap(); field.typeText(language.fieldValue + "\n")
    assertValue(language.fieldValue, of: field)

    let check = app.switches[language.checklistItem].firstMatch
    reveal(check, app: app, withinTaskContent: true)
    XCTAssertEqual(check.value as? String, "0")
    capture(app, "Lorvex rich task \(language.rawValue) - original checklist before tap")
    tapActualSwitch(in: check, app: app)
    assertValue("1", of: check)
    waitForSaved(taskID, app: app)
    capture(app, "Lorvex rich task \(language.rawValue) - real control state before reopen")

    closeDetail(app)
    app.terminate()
    app.launch()
    try reopen(title, id: taskID, app: app, language: language)
    let restoredField = richField(language.fieldLabel, app: app)
    reveal(restoredField, app: app, withinTaskContent: true)
    assertValue(language.fieldValue, of: restoredField)
    let restoredCheck = app.switches[language.checklistItem].firstMatch
    reveal(restoredCheck, app: app, withinTaskContent: true)
    assertValue("1", of: restoredCheck)

    // This is the original rich component's button, not the host toolbar.
    let action = richAction(language.completeAction, app: app)
    reveal(action, app: app, withinTaskContent: true); action.tap()
    XCTAssertTrue(app.buttons["task.detail.reopen"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["task.detail.complete"].exists)
    capture(app, "Lorvex rich task \(language.rawValue) - canonical completion from content")
    app.buttons["task.detail.reopen"].tap()
    XCTAssertTrue(app.buttons["task.detail.complete"].waitForExistence(timeout: 10))
    reveal(restoredField, app: app, withinTaskContent: true)
    assertValue(language.fieldValue, of: restoredField)

    // A final edit closes immediately through the real host Done. No Return,
    // Saved wait, or delay may mask the original interpreter/host commit barrier.
    let valueAtClose = language.fieldValue + " 2"
    restoredField.tap()
    app.typeKey("a", modifierFlags: .command)
    app.typeText(valueAtClose)
    closeDetail(app)
    app.terminate()
    app.launch()
    try reopen(title, id: taskID, app: app, language: language)
    let committedField = richField(language.fieldLabel, app: app)
    reveal(committedField, app: app, withinTaskContent: true)
    assertValue(valueAtClose, of: committedField)
    let committedCheck = app.switches[language.checklistItem].firstMatch
    reveal(committedCheck, app: app, withinTaskContent: true)
    assertValue("1", of: committedCheck)
    capture(app, "Lorvex rich task \(language.rawValue) - immediate Done after final input")

    // The full task form owns a separate draft controller. Its Save must drain
    // the original editor too, before the canonical draft transaction reads it.
    let fullEdit = app.buttons["task.detail.edit"]
    XCTAssertTrue(fullEdit.waitForExistence(timeout: 5)); fullEdit.tap()
    let form = element("task.edit.richContent", app: app)
    let formMountDeadline = ProcessInfo.processInfo.systemUptime + 10
    XCTAssertTrue(form.waitForExistence(timeout: 10))
    let formField = form.textFields.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND placeholderValue == %@",
      "openui-native-Input-", language.fieldLabel)).firstMatch
    revealInTaskForm(formField, app: app, mountDeadline: formMountDeadline)
    assertValue(valueAtClose, of: formField)
    let valueAtFormSave = language.fieldValue + " 3"
    // Use the field's logical end and native deletion. Cmd+A in the enclosing
    // Form can leave the caret unselected and append to the previous value.
    formField.coordinate(withNormalizedOffset: CGVector(
      dx: language == .he ? 0.05 : 0.95, dy: 0.5)).tap()
    app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: valueAtClose.count))
    // An empty native TextField can expose its placeholder as its AX value.
    expectation(for: NSPredicate(format: "value == %@ OR value == placeholderValue", ""),
      evaluatedWith: formField)
    waitForExpectations(timeout: 10)
    app.typeText(valueAtFormSave)
    let formSave = app.buttons["task.edit.save"]
    XCTAssertTrue(formSave.waitForExistence(timeout: 5)); formSave.tap()
    XCTAssertTrue(formSave.waitForNonExistence(timeout: 10))
    closeDetail(app)
    app.terminate()
    app.launch()
    try reopen(title, id: taskID, app: app, language: language)
    let committedFormField = richField(language.fieldLabel, app: app)
    reveal(committedFormField, app: app, withinTaskContent: true)
    assertValue(valueAtFormSave, of: committedFormField)
    let committedFormCheck = app.switches[language.checklistItem].firstMatch
    reveal(committedFormCheck, app: app, withinTaskContent: true)
    assertValue("1", of: committedFormCheck)
    capture(app, "Lorvex rich task \(language.rawValue) - immediate full-form Save persisted")
  }

  @MainActor
  func testReminderContentPersistsAndReschedulesTheSameReminder() throws {
    continueAfterFailure = false
    let language = try currentLanguage()
    let app = launch(language)
    let title = language.reminderPrefix + String(UUID().uuidString.prefix(8))
    let taskID = try createAndOpen(title, app: app, language: language)
    reveal(app.buttons["task.detail.add"], app: app, withinTaskContent: true)
    app.buttons["task.detail.add"].tap()
    app.buttons[language.reminder].tap()
    let hour = app.buttons["task.detail.reminders.preset.inOneHour"]
    reveal(hour, app: app); hour.tap()

    let row = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@", "task.detail.reminder.")).firstMatch
    reveal(row, app: app, withinTaskContent: true)
    let reminderID = String(row.identifier.dropFirst("task.detail.reminder.".count))
    XCTAssertFalse(reminderID.isEmpty)
    let originalTime = row.label
    let edit = app.buttons["reminder.richContent.edit." + reminderID]
    reveal(edit, app: app, withinTaskContent: true); edit.tap()
    insertRows("form", title: language.reminderContentTitle,
               label: language.reminderField, app: app)
    insertAction(language.remindLaterAction, app: app)
    saveEditor(app)

    let field = richField(language.reminderField, app: app)
    reveal(field, app: app, withinTaskContent: true); field.tap(); field.typeText(language.reminderValue + "\n")
    assertValue(language.reminderValue, of: field)
    waitForSaved(reminderID, app: app)
    let later = richAction(language.remindLaterAction, app: app)
    reveal(later, app: app, withinTaskContent: true); later.tap()
    let sameRow = element("task.detail.reminder." + reminderID, app: app)
    expectation(for: NSPredicate(format: "label != %@", originalTime), evaluatedWith: sameRow)
    waitForExpectations(timeout: 10)
    let changedTime = sameRow.label
    XCTAssertFalse(changedTime.isEmpty)
    XCTAssertTrue(app.buttons["reminder.richContent.edit." + reminderID].exists)
    capture(app, "Lorvex rich reminder \(language.rawValue) - same reminder rescheduled from content")

    closeDetail(app)
    app.terminate()
    app.launch()
    try reopen(title, id: taskID, app: app, language: language)
    let restoredRow = element("task.detail.reminder." + reminderID, app: app)
    reveal(restoredRow, app: app, withinTaskContent: true)
    XCTAssertEqual(restoredRow.label, changedTime)
    let restoredField = richField(language.reminderField, app: app)
    reveal(restoredField, app: app, withinTaskContent: true)
    assertValue(language.reminderValue, of: restoredField)
    XCTAssertFalse(element("lorvex-rich-save-error", app: app).exists)
    capture(app, "Lorvex rich reminder \(language.rawValue) - durable content after process restart")
  }

  @MainActor
  func testEditableTableCommitsOriginalStateAndNativeChartFitsTaskContent() throws {
    continueAfterFailure = false
    let language = try currentLanguage()
    let app = launch(language)
    let title = language.tablePrefix + String(UUID().uuidString.prefix(8))
    let taskID = try createAndOpen(title, app: app, language: language)
    reveal(app.buttons["task.richContent.edit"], app: app, withinTaskContent: true)
    app.buttons["task.richContent.edit"].tap()
    chooseTemplate("table", app: app)
    let first = app.textFields["hanlin-rich-insert-first-column"]
    XCTAssertTrue(first.waitForExistence(timeout: 5)); first.tap(); first.typeText(language.itemColumn)
    let second = app.textFields["hanlin-rich-insert-second-column"]
    second.tap(); second.typeText(language.countColumn)
    app.textFields["hanlin-rich-insert-row-label-0"].tap()
    app.textFields["hanlin-rich-insert-row-label-0"].typeText(language.tableItem)
    app.textFields["hanlin-rich-insert-row-value-0"].tap()
    app.textFields["hanlin-rich-insert-row-value-0"].typeText("2")
    confirmInsertion(app,
      input: .init(identifier: "hanlin-rich-insert-row-value-0", type: .textField, value: "2"),
      additionalInputs: [
        .init(identifier: "hanlin-rich-insert-first-column", type: .textField, value: language.itemColumn),
        .init(identifier: "hanlin-rich-insert-second-column", type: .textField, value: language.countColumn),
        .init(identifier: "hanlin-rich-insert-row-label-0", type: .textField, value: language.tableItem)
      ])

    chooseTemplate("chart", app: app)
    let chartTitle = app.textFields["hanlin-rich-insert-title"]
    XCTAssertTrue(chartTitle.waitForExistence(timeout: 5))
    chartTitle.tap(); chartTitle.typeText(language.chartTitle)
    app.textFields["hanlin-rich-insert-row-label-0"].tap()
    app.textFields["hanlin-rich-insert-row-label-0"].typeText(language.chartCategory)
    app.textFields["hanlin-rich-insert-row-value-0"].tap()
    app.textFields["hanlin-rich-insert-row-value-0"].typeText("20")
    confirmInsertion(app,
      input: .init(identifier: "hanlin-rich-insert-row-value-0", type: .textField, value: "20"),
      additionalInputs: [
        .init(identifier: "hanlin-rich-insert-title", type: .textField, value: language.chartTitle),
        .init(identifier: "hanlin-rich-insert-row-label-0", type: .textField, value: language.chartCategory)
      ])
    saveEditor(app)

    let table = app.webViews.containing(.staticText, identifier: language.tableItem).firstMatch
    let originalCell = table.staticTexts["2"].firstMatch
    reveal(originalCell, app: app, withinTaskContent: true)
    // Original upstream EditableTable selects on the first tap and edits on
    // the second; Enter commits the cell, then Save Changes writes its state.
    originalCell.tap(); originalCell.tap()
    let edit = table.textFields.matching(NSPredicate(format: "value == %@", "2")).firstMatch
    XCTAssertTrue(edit.waitForExistence(timeout: 5))
    XCTAssertEqual(edit.value as? String, "2")
    // The original cell already focuses its input. A third tap can hit the
    // moving keyboard; type into the focused control without retargeting by value.
    app.typeKey("a", modifierFlags: .command)
    app.typeText("3\n")
    let commit = table.buttons["Save Changes"].firstMatch
    reveal(commit, app: app, withinTaskContent: true); commit.tap()
    waitForSaved(taskID, app: app)
    XCTAssertFalse(element("lorvex-rich-save-error", app: app).exists)
    XCTAssertFalse(element("hanlin-rich-document-error", app: app).exists)
    XCTAssertTrue(table.staticTexts["3"].waitForExistence(timeout: 10))
    capture(app, "Lorvex rich table \(language.rawValue) - original editable cell committed")

    let chart = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@", "openui-native-BarChart-")).firstMatch
    reveal(chart, app: app, withinTaskContent: true)
    XCTAssertGreaterThan(chart.frame.height, 120)
    XCTAssertTrue(app.frame.contains(chart.frame))
    capture(app, "Lorvex rich chart \(language.rawValue) - native original chart inside task")

    closeDetail(app)
    app.terminate()
    app.launch()
    try reopen(title, id: taskID, app: app, language: language)
    let restored = app.webViews.containing(.staticText, identifier: language.tableItem).firstMatch
    let restoredValue = restored.staticTexts["3"].firstMatch
    reveal(restoredValue, app: app, withinTaskContent: true)
    XCTAssertTrue(restoredValue.exists)
    XCTAssertFalse(restored.staticTexts["2"].exists)
    capture(app, "Lorvex rich table \(language.rawValue) - saved cell after process restart")
  }

  /// A bounded replay of a retained, already-authored synthetic failure.
  /// The release matrix still runs the three complete fresh-fixture methods.
  @MainActor
  func testPreservedTaskTypingDiagnostic() throws {
    continueAfterFailure = false
    let environment = ProcessInfo.processInfo.environment
    guard let taskID = environment["LORVEX_RICH_DIAGNOSTIC_TASK_ID"],
      let title = environment["LORVEX_RICH_DIAGNOSTIC_TASK_TITLE"],
      let initialValue = environment["LORVEX_RICH_DIAGNOSTIC_INITIAL_VALUE"]
    else {
      throw XCTSkip("Only the explicit preserved-fixture diagnostic supplies this fixture.")
    }
    let language = try currentLanguage()
    XCTAssertNotNil(UUID(uuidString: taskID))
    XCTAssertTrue(title.hasPrefix(language.taskPrefix))
    XCTAssertFalse(initialValue.isEmpty)
    XCTAssertLessThan(initialValue.count, 512)
    let app = launch(language)
    try reopen(title, id: taskID, app: app, language: language)
    let field = richField(language.fieldLabel, app: app)
    reveal(field, app: app)
    assertValue(initialValue, of: field)
    capture(app, "Lorvex retained field diagnostic - original saved failure")
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: initialValue.count)
      + language.fieldValue + "\n")
    assertValue(language.fieldValue, of: field)
    waitForSaved(taskID, app: app)
    capture(app, "Lorvex retained field diagnostic - full typed value saved")
    closeDetail(app)
    app.terminate()
    app.launch()
    try reopen(title, id: taskID, app: app, language: language)
    let restoredField = richField(language.fieldLabel, app: app)
    reveal(restoredField, app: app)
    assertValue(language.fieldValue, of: restoredField)
    waitForSaved(taskID, app: app)
    capture(app, "Lorvex retained field diagnostic - full typed value after restart")
    closeDetail(app)
  }

  @MainActor
  private func launch(_ language: Language) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = [
      "-setupCompleted", "YES", "-AppleLanguages", "(\(language.rawValue))",
      "-AppleLocale", language == .he ? "he_IL" : "en_US"
    ]
    app.launchEnvironment["LORVEX_CLOUD_SYNC"] = "off"
    // Diagnostic branch only: pass the two explicitly admitted probe inputs.
    let environment = ProcessInfo.processInfo.environment
    if environment["LORVEX_UI_ANIMATION_IDLE_PROBE"] == "1",
      let probeID = environment["LORVEX_UI_PROBE_ID"], UUID(uuidString: probeID) != nil
    {
      app.launchEnvironment["LORVEX_UI_ANIMATION_IDLE_PROBE"] = "1"
      app.launchEnvironment["LORVEX_UI_PROBE_ID"] = probeID
    }
    app.launch()
    return app
  }

  @MainActor
  private func openWorkspace(_ app: XCUIApplication, language: Language) {
    let tab = app.tabBars.buttons[language.tasks].firstMatch
    if tab.waitForExistence(timeout: 15) { tab.tap() }
    else {
      let button = app.buttons[language.tasks].firstMatch
      XCTAssertTrue(button.waitForExistence(timeout: 15)); button.tap()
    }
    let open = app.buttons["lorvex.visual.open"]
    XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
    XCTAssertTrue(app.buttons["task-workspace.create"].waitForExistence(timeout: 10))
  }

  @MainActor
  private func selectTable(_ app: XCUIApplication) {
    let table = app.buttons["task-workspace.tab.table"]
    XCTAssertTrue(table.waitForExistence(timeout: 10))
    let picker = app.scrollViews.containing(.button, identifier: "task-workspace.tab.table").firstMatch
    XCTAssertTrue(picker.waitForExistence(timeout: 5))
    // Match the canonical Workspace gate: use the observed strip geometry
    // before hit-testing, then physically scroll the offscreen tab in EN/RTL.
    for _ in 0..<5 {
      let viewport = picker.frame.intersection(app.frame)
      let frame = table.frame
      if !viewport.isEmpty && !frame.isEmpty && viewport.contains(frame) { break }
      if frame.maxX > viewport.maxX { picker.swipeLeft() }
      else if frame.minX < viewport.minX { picker.swipeRight() }
      else { XCTFail("The actual mode strip must be visible before selecting Table."); return }
    }
    let viewport = picker.frame.intersection(app.frame)
    guard !viewport.isEmpty, !table.frame.isEmpty, viewport.contains(table.frame) else {
      XCTFail("The Table tab must enter the actual visible mode strip."); return
    }
    XCTAssertTrue(table.isHittable); table.tap()
    expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: table)
    waitForExpectations(timeout: 5)
    XCTAssertTrue(element("task-workspace.table", app: app).waitForExistence(timeout: 10))
  }

  @MainActor
  private func createAndOpen(
    _ title: String, app: XCUIApplication, language: Language
  ) throws -> String {
    openWorkspace(app, language: language)
    app.buttons["task-workspace.create"].tap()
    let input = app.textFields["lorvex.visual.create.title"]
    XCTAssertTrue(input.waitForExistence(timeout: 5))
    input.tap(); input.typeText(title)
    app.buttons["lorvex.visual.create.save"].tap()
    XCTAssertTrue(input.waitForNonExistence(timeout: 10))
    // The canonical workspace intentionally has an empty-state surface until
    // a real task exists. Match the original gate's create-then-select order.
    selectTable(app)
    search(title, app: app, language: language)
    let task = app.buttons.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND label == %@", "task-workspace.open.", title)).firstMatch
    XCTAssertTrue(task.waitForExistence(timeout: 10))
    let id = String(task.identifier.dropFirst("task-workspace.open.".count))
    XCTAssertNotNil(UUID(uuidString: id))
    task.tap()
    let detailTitle = app.staticTexts["task.detail.title"]
    XCTAssertTrue(detailTitle.waitForExistence(timeout: 10))
    XCTAssertEqual(detailTitle.label, title)
    XCTAssertTrue(detailTitle.isHittable)
    capture(app, "Lorvex rich \(language.rawValue) - canonical detail before authoring")
    return id
  }

  @MainActor
  private func reopen(
    _ title: String, id: String, app: XCUIApplication, language: Language
  ) throws {
    openWorkspace(app, language: language)
    selectTable(app)
    search(title, app: app, language: language)
    let task = app.buttons["task-workspace.open." + id]
    XCTAssertTrue(task.waitForExistence(timeout: 10)); task.tap()
    XCTAssertTrue(app.staticTexts["task.detail.title"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.staticTexts["task.detail.title"].label, title)
  }

  @MainActor
  private func search(_ value: String, app: XCUIApplication, language: Language) {
    let clear = app.buttons[language.clearSearch]
    if clear.exists { clear.tap() }
    let field = app.textFields["task-workspace.search"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap(); field.typeText(value + "\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
  }

  @MainActor
  private func chooseTemplate(_ name: String, app: XCUIApplication) {
    let add = app.buttons["hanlin-rich-document-add"]
    reveal(add, app: app); add.tap()
    let item = app.buttons["hanlin-rich-template-" + name]
    XCTAssertTrue(item.waitForExistence(timeout: 5)); item.tap()
  }

  @MainActor
  private func insertText(_ text: String, app: XCUIApplication) {
    chooseTemplate("text", app: app)
    let field = app.textViews["hanlin-rich-insert-content"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap(); field.typeText(text)
    confirmInsertion(app,
      input: .init(identifier: "hanlin-rich-insert-content", type: .textView, value: text))
  }

  @MainActor
  private func insertRows(_ kind: String, title: String, label: String, app: XCUIApplication) {
    chooseTemplate(kind, app: app)
    let heading = app.textFields["hanlin-rich-insert-title"]
    XCTAssertTrue(heading.waitForExistence(timeout: 5))
    heading.tap(); heading.typeText(title)
    let row = app.textFields["hanlin-rich-insert-row-label-0"]
    row.tap(); row.typeText(label)
    confirmInsertion(app,
      input: .init(identifier: "hanlin-rich-insert-row-label-0", type: .textField, value: label),
      additionalInputs: [
        .init(identifier: "hanlin-rich-insert-title", type: .textField, value: title)
      ])
  }

  @MainActor
  private func insertAction(_ title: String, app: XCUIApplication) {
    chooseTemplate("action", app: app)
    let picker = element("hanlin-rich-insert-action", app: app)
    XCTAssertTrue(picker.waitForExistence(timeout: 5)); picker.tap()
    let button = app.buttons[title].firstMatch
    if button.waitForExistence(timeout: 3) { button.tap() }
    else {
      let text = app.staticTexts[title].firstMatch
      XCTAssertTrue(text.waitForExistence(timeout: 5)); text.tap()
    }
    let pickerLabel = ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] == "he" ? "פעולה" : "Action"
    confirmInsertion(app,
      input: .init(pickerIdentifier: "hanlin-rich-insert-action",
                   label: pickerLabel, selection: title))
  }

  @MainActor
  private func confirmInsertion(
    _ app: XCUIApplication, input: NativeModalReadinessInput,
    additionalInputs: [NativeModalReadinessInput] = []
  ) {
    let confirm = app.buttons["hanlin-rich-insert-confirm"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    let cancelLabel = ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] == "he" ? "ביטול" : "Cancel"
    guard waitForNativeModalActionReadiness(
      app, actionIdentifier: "hanlin-rich-insert-confirm", input: input,
      additionalInputs: additionalInputs, cancelLabel: cancelLabel)
    else { return }
    confirm.tap()
    let insertedWithinDeadline = confirm.waitForNonExistence(timeout: 10)
    XCTAssertTrue(insertedWithinDeadline)
  }

  @MainActor
  private func saveEditor(_ app: XCUIApplication) {
    let save = app.buttons["lorvex-rich-editor-save"]
    XCTAssertTrue(save.waitForExistence(timeout: 5)); save.tap()
    XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    XCTAssertFalse(element("lorvex-rich-editor-save-error", app: app).exists)
  }

  @MainActor
  private func richField(_ label: String, app: XCUIApplication) -> XCUIElement {
    app.textFields.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND placeholderValue == %@",
      "openui-native-Input-", label)).firstMatch
  }

  @MainActor
  private func richAction(_ title: String, app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND label == %@", "openui-native-Button-", title)).firstMatch
  }

  @MainActor
  private func tapActualSwitch(in row: XCUIElement, app: XCUIApplication) {
    // SwiftUI exposes both a labeled row and the smaller UIKit switch. A row
    // center can land on its inert label. Use the actual control, including RTL.
    let bounds = row.frame.insetBy(dx: -4, dy: -4)
    func isInnerControl(_ candidate: XCUIElement) -> Bool {
      !candidate.frame.isEmpty && candidate.frame.width < row.frame.width / 2
        && bounds.contains(candidate.frame)
    }
    let descendants = row.descendants(matching: .switch)
      .allElementsBoundByIndex.filter(isInnerControl)
    // Some OS accessibility snapshots expose the UIKit control beside the
    // labeled row instead of below it. Its observed contained frame still scopes
    // the target uniquely; no absolute screen position or trailing edge is used.
    let controls = descendants.isEmpty
      ? app.switches.allElementsBoundByIndex.filter(isInnerControl) : descendants
    XCTAssertEqual(controls.count, 1, "The labeled row must contain one physical switch.")
    guard controls.count == 1 else { return }
    XCTAssertTrue(controls[0].isHittable)
    controls[0].tap()
  }

  @MainActor
  private func waitForSaved(_ id: String, app: XCUIApplication) {
    let saved = app.staticTexts["lorvex-rich-saved-" + id]
    reveal(saved, app: app, withinTaskContent: true)
    XCTAssertTrue(saved.waitForExistence(timeout: 10))
    XCTAssertFalse(element("lorvex-rich-save-error", app: app).exists)
  }

  @MainActor
  private func assertValue(_ value: String, of item: XCUIElement) {
    XCTAssertTrue(item.waitForExistence(timeout: 10))
    expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: item)
    waitForExpectations(timeout: 10)
  }

  @MainActor
  private func closeDetail(_ app: XCUIApplication) {
    let close = app.buttons["lorvex.visual.detail.close"]
    XCTAssertTrue(close.waitForExistence(timeout: 5)); close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 10))
  }

  @MainActor
  private func element(_ id: String, app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: id).firstMatch
  }

  @MainActor
  private func revealInTaskForm(_ item: XCUIElement, app: XCUIApplication, mountDeadline: TimeInterval) {
    // The editor mounts asynchronously. Share the form's existing ten-second
    // window; never scroll a missing native control while its row is mounting.
    let mounted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      item.exists && !item.frame.isEmpty
    }, object: item)
    let mountResult = XCTWaiter.wait(for: [mounted],
      timeout: max(0, mountDeadline - ProcessInfo.processInfo.systemUptime))
    XCTAssertEqual(mountResult, .completed, "The actual form field must finish mounting.")
    guard mountResult == .completed else { return }

    let navigation = app.navigationBars.containing(.button, identifier: "task.edit.save").firstMatch
    func formViewport(_ content: XCUIElement) -> CGRect {
      guard content.exists, navigation.exists else { return .null }
      let bounds = content.frame.intersection(app.frame)
      let bar = navigation.frame
      guard !bounds.isNull, abs(bounds.minX - bar.minX) < 1,
            abs(bounds.width - bar.width) < 1 else { return .null }
      let top = max(bounds.minY, bar.maxY)
      guard bounds.maxY > top else { return .null }
      return CGRect(x: bounds.minX, y: top, width: bounds.width, height: bounds.maxY - top)
    }
    // Apply the active Save navigation's geometry before requiring one Form.
    // Keep the selected collection by index when the Form virtualizes its rich row.
    let candidates = app.collectionViews.allElementsBoundByIndex.filter {
      $0.descendants(matching: .any).matching(identifier: "task.edit.richContent").firstMatch.exists
    }
    let collections = candidates.filter { !formViewport($0).isNull }
    if collections.count != 1 {
      let frames = candidates.prefix(8).enumerated().map { index, candidate in
        "candidate[\(index)] frame=\(candidate.exists ? candidate.frame : .null) viewport=\(formViewport(candidate))"
      }
      let diagnostic = XCTAttachment(string: ([
        "candidates=\(candidates.count) eligible=\(collections.count) recorded=\(frames.count)",
        "navigation=\(navigation.exists ? navigation.frame : .null) app=\(app.frame)",
        "field=\(item.exists ? item.frame : .null)"
      ] + frames).joined(separator: "\n"))
      diagnostic.name = "Lorvex rich full-form collection candidates"
      diagnostic.lifetime = .keepAlways; add(diagnostic)
      capture(app, "Lorvex rich full-form collection selection")
    }
    XCTAssertEqual(collections.count, 1, "The rich editor must belong to one front Form.")
    guard collections.count == 1 else { return }
    let content = collections[0]
    func viewport() -> CGRect { formViewport(content) }

    var lastVisibleSwipeUp: Bool?
    for _ in 0..<14 {
      let visible = viewport()
      guard !visible.isNull else { break }
      let frame = item.exists ? item.frame : .null
      let swipeUp: Bool
      if !frame.isNull && !frame.isEmpty {
        if visible.contains(frame) {
          if item.isHittable { return }
          // A visible field that is still mounting is not a reason to scroll.
          let hittable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            item.exists && viewport().contains(item.frame) && item.isHittable
          }, object: item)
          if XCTWaiter.wait(for: [hittable],
              timeout: max(0, mountDeadline - ProcessInfo.processInfo.systemUptime)) == .completed {
            return
          }
          break
        }
        if frame.minY < visible.minY { swipeUp = false }
        else if frame.maxY > visible.maxY { swipeUp = true }
        else { break }
      } else {
        guard let previous = lastVisibleSwipeUp else { break }
        swipeUp = !previous
      }
      let origin = content.coordinate(withNormalizedOffset: .zero)
      let bounds = content.frame
      let offset = visible.height * 0.15
      let startY = visible.midY + (swipeUp ? offset : -offset)
      let endY = visible.midY + (swipeUp ? -offset : offset)
      let start = origin.withOffset(CGVector(dx: visible.midX - bounds.minX, dy: startY - bounds.minY))
      let end = origin.withOffset(CGVector(dx: visible.midX - bounds.minX, dy: endY - bounds.minY))
      start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
      if !frame.isNull && !frame.isEmpty { lastVisibleSwipeUp = swipeUp }
    }
    capture(app, "Lorvex rich full-form control unreachable")
    XCTAssertTrue(item.exists)
    XCTAssertTrue(item.isHittable, "The actual form control must be reachable.")
    XCTAssertTrue(viewport().contains(item.frame), "The control must fit inside its visible content viewport.")
  }

  @MainActor
  private func reveal(_ item: XCUIElement, app: XCUIApplication, withinTaskContent: Bool = false) {
    let scrollTarget: XCUIElement
    if withinTaskContent {
      // Detail rows are virtualized. Use their semantic family only to select
      // the front collection, then retain the unfiltered base-query element.
      let detailRows = NSPredicate(
        format: "identifier BEGINSWITH %@ OR identifier == %@ OR identifier BEGINSWITH %@",
        "task.detail.", "task.richContent", "reminder.richContent.")
      let candidates = app.collectionViews.allElementsBoundByIndex.filter {
        $0.descendants(matching: .any).matching(detailRows).firstMatch.exists
      }
      let collections = candidates.filter { content in
        guard !taskContentViewport(app, content: content).isNull else { return false }
        guard item.exists else { return true }
        let targets = content.descendants(matching: item.elementType)
        let identifier = item.identifier
        if !identifier.isEmpty { return targets.matching(identifier: identifier).firstMatch.exists }
        return targets.matching(NSPredicate(format: "label == %@", item.label)).firstMatch.exists
      }
      if collections.count != 1 {
        let frames = candidates.prefix(8).enumerated().map { index, candidate in
          "candidate[\(index)] frame=\(candidate.exists ? candidate.frame : .null) viewport=\(taskContentViewport(app, content: candidate))"
        }
        let diagnostic = XCTAttachment(string: ([
          "candidates=\(candidates.count) eligible=\(collections.count) recorded=\(frames.count)",
          "target=\(item.exists ? item.frame : .null)"
        ] + frames).joined(separator: "\n"))
        diagnostic.name = "Lorvex rich task-detail collection candidates"
        diagnostic.lifetime = .keepAlways; add(diagnostic)
        capture(app, "Lorvex rich task-detail collection selection")
      }
      XCTAssertEqual(collections.count, 1, "The control must belong to one front task-detail collection.")
      guard collections.count == 1 else { return }
      scrollTarget = collections[0]
    } else {
      scrollTarget = app
    }
    for _ in 0..<14 {
      let viewport = withinTaskContent ? taskContentViewport(app, content: scrollTarget) : app.frame
      guard !viewport.isNull && !viewport.isEmpty else {
        capture(app, "Lorvex rich task-detail viewport unavailable")
        break
      }
      if item.exists && viewport.contains(item.frame) && item.isHittable { return }
      if withinTaskContent, item.exists {
        let frame = item.frame
        let overlap = viewport.intersection(frame)
        if !frame.isEmpty, !overlap.isNull, !overlap.isEmpty,
          frame.minX >= viewport.minX, frame.maxX <= viewport.maxX,
          frame.height < viewport.height, !viewport.contains(frame)
        {
          // The rendered table can consume a swipe through the center of the
          // sheet. Begin this measured drag in the native collection gutter.
          let padding = min(CGFloat(12), (viewport.height - frame.height) / 2)
          let dy = frame.maxY > viewport.maxY
            ? viewport.maxY - frame.maxY - padding
            : viewport.minY - frame.minY + padding
          let origin = app.coordinate(withNormalizedOffset: .zero)
          let y = overlap.midY - app.frame.minY
          let endY = min(viewport.maxY - 8, max(viewport.minY + 8, overlap.midY + dy))
          let x = viewport.minX + 12 - app.frame.minX
          let start = origin.withOffset(CGVector(dx: x, dy: y))
          let end = origin.withOffset(CGVector(dx: x, dy: endY - app.frame.minY))
          start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow,
            thenHoldForDuration: 0.25)
          continue
        }
      }
      let upperEdge = withinTaskContent ? viewport.minY : app.frame.minY + 100
      if item.exists && !item.frame.isEmpty && item.frame.minY < upperEdge {
        scrollTarget.swipeDown(velocity: .slow)
      } else { scrollTarget.swipeUp(velocity: .slow) }
    }
    capture(app, "Lorvex rich control unreachable - " + item.identifier)
    XCTAssertTrue(item.exists)
    XCTAssertTrue(item.isHittable, "The actual control must be reachable: " + item.identifier)
    let viewport = withinTaskContent ? taskContentViewport(app, content: scrollTarget) : app.frame
    XCTAssertTrue(viewport.contains(item.frame), "The control must fit inside its visible content viewport.")
  }

  @MainActor
  private func taskContentViewport(_ app: XCUIApplication, content: XCUIElement) -> CGRect {
    let navigation = app.navigationBars.containing(.button, identifier: "lorvex.visual.detail.close").firstMatch
    guard content.exists, navigation.exists else { return .null }
    let bounds = content.frame.intersection(app.frame)
    let bar = navigation.frame
    guard !bounds.isNull, abs(bounds.minX - bar.minX) < 1,
          abs(bounds.width - bar.width) < 1 else { return .null }
    let top = max(bounds.minY, bar.maxY)
    let keyboard = app.keyboards.firstMatch
    let bottom = keyboard.exists ? min(bounds.maxY, keyboard.frame.minY) : bounds.maxY
    guard bottom > top else { return .null }
    // WebKit may report off-content cells as hittable, including behind the
    // actual sheet navigation bar. Task-detail calls opt into this guard.
    return CGRect(x: bounds.minX, y: top, width: bounds.width, height: bottom - top)
  }

  @MainActor
  private func capture(_ app: XCUIApplication, _ name: String) {
    let hierarchy = XCTAttachment(string: app.debugDescription)
    hierarchy.name = name + " hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.name = name; screenshot.lifetime = .keepAlways; add(screenshot)
  }

  private func currentLanguage() throws -> Language {
    try XCTUnwrap(Language(rawValue: ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] ?? "en"))
  }

  private enum Language: String {
    case en, he
    var tasks: String { self == .he ? "משימות" : "Tasks" }
    var clearSearch: String { self == .he ? "ניקוי חיפוש" : "Clear search" }
    var taskPrefix: String { self == .he ? "תוכן עשיר " : "Rich task " }
    var reminderPrefix: String { self == .he ? "תזכורת עשירה " : "Rich reminder " }
    var prose: String { self == .he ? "הכנת האירוע כוללת תוכן ושדות הניתנים לעריכה." : "Event preparation combines prose and editable controls." }
    var formTitle: String { self == .he ? "פרטי הביצוע" : "Execution details" }
    var fieldLabel: String { self == .he ? "איש קשר" : "Contact person" }
    var fieldValue: String { self == .he ? "דוד כהן" : "David Cohen" }
    var checklistTitle: String { self == .he ? "הכנות" : "Preparation" }
    var checklistItem: String { self == .he ? "בדיקת הציוד" : "Check the equipment" }
    var completeAction: String { self == .he ? "השלמת המשימה" : "Complete task" }
    var reminder: String { self == .he ? "תזכורת" : "Reminder" }
    var reminderContentTitle: String { self == .he ? "פרטי התזכורת" : "Reminder details" }
    var reminderField: String { self == .he ? "מקום המפגש" : "Meeting location" }
    var reminderValue: String { self == .he ? "כניסה ראשית" : "Main entrance" }
    var remindLaterAction: String { self == .he ? "הזכר לי בעוד 15 דקות" : "Remind me in 15 minutes" }
    var tablePrefix: String { self == .he ? "טבלה עשירה " : "Rich table " }
    var itemColumn: String { self == .he ? "פריט" : "Item" }
    var countColumn: String { self == .he ? "כמות" : "Count" }
    var tableItem: String { self == .he ? "כרטיסים" : "Tickets" }
    var chartTitle: String { self == .he ? "תקציב האירוע" : "Event budget" }
    var chartCategory: String { self == .he ? "נסיעה" : "Travel" }
  }
}
