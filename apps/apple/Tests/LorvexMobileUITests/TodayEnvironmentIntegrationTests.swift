import XCTest

/// Exercises the shipping Today adapter and the original Zmanim/Maps/Hebcal/MET
/// components. Run each case on an owned disposable simulator data set; the
/// empty-Today case requires the actual fresh managed store, not a DB-path
/// override (sandboxed app builds intentionally ignore that override).
///
/// LORVEX_TEST_LANGUAGE selects the existing en/he acceptance profile. Network
/// cases require real provider responses: absence is a retained failure, never
/// a skipped case or a manufactured forecast. These cases do not claim offline
/// cache coverage, an unavailable network condition must be qualified separately.
final class TodayEnvironmentIntegrationTests: XCTestCase {
  @MainActor
  func testSunArcRemainsThroughEmptyTodayTaskCreationAndRestart() throws {
    continueAfterFailure = false
    let app = makeApp()
    app.launch()
    defer { app.terminate() }

    assertSunArc(in: app)
    openSettings(in: app)
    removeSelectedCityIfPresent(in: app)
    setSwitch(copy("Weather", "מזג אוויר"), to: true, in: app)
    setSwitch(copy("Live sky background", "רקע שמיים חי"), to: true, in: app)
    closeSettings(in: app)
    assertUnavailableSunTimes(in: app)
    XCTAssertFalse(app.buttons["today.environment.weather"].exists)

    let firstTitle = element("today.firstTask.title", in: app)
    XCTAssertTrue(firstTitle.waitForExistence(timeout: 10),
                  "This case requires an actual empty, disposable managed store.")
    reveal(firstTitle, in: app)
    let title = uniqueTitle("Today environment", "סביבת היום")
    firstTitle.tap()
    firstTitle.typeText(title)
    let addTask = app.buttons["today.firstTask.add"]
    reveal(addTask, in: app)
    tap(addTask)
    XCTAssertTrue(firstTitle.waitForNonExistence(timeout: 10))
    XCTAssertFalse(element("today.firstTask.error", in: app).exists)
    let row = taskRow(title, in: app)
    XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
    let savedRowID = row.identifier
    XCTAssertFalse(savedRowID.isEmpty)

    reveal(element("today.sun", in: app), in: app, towardTop: true)
    assertUnavailableSunTimes(in: app)
    openAndCloseOriginalHanlin(in: app)
    reveal(taskRow(title, in: app), in: app)
    XCTAssertEqual(taskRow(title, in: app).identifier, savedRowID)
    attach(app, "Original SunArc with the actual newly saved Today task")

    app.terminate()
    app.launch()
    assertUnavailableSunTimes(in: app)
    reveal(taskRow(title, in: app), in: app)
    XCTAssertEqual(taskRow(title, in: app).identifier, savedRowID,
                   "The original store must reopen the same task, not a replacement row.")
    tap(taskRow(title, in: app))
    let detail = element("task.detail.title", in: app)
    XCTAssertTrue(detail.waitForExistence(timeout: 8), app.debugDescription)
    XCTAssertTrue(detail.label.contains(title) || (detail.value as? String)?.contains(title) == true)
    attach(app, "The same stored task remains reachable after Today reopens")
  }

  @MainActor
  func testOriginalCitySearchClearChangeAndIndependentSettingsPersist() throws {
    continueAfterFailure = false
    let app = makeApp()
    app.launch()
    defer { app.terminate() }

    openSettings(in: app)
    removeSelectedCityIfPresent(in: app)
    setSwitch(copy("Weather", "מזג אוויר"), to: false, in: app)
    setSwitch(copy("Live sky background", "רקע שמיים חי"), to: true, in: app)
    selectOriginalCity(query: "Jerusalem, Israel", names: ["Jerusalem", "ירושלים"], in: app)
    let firstCity = app.buttons["today.environment.settings"].label
    XCTAssertTrue(firstCity.contains("Jerusalem") || firstCity.contains("ירושלים"))
    XCTAssertFalse(app.buttons["today.environment.weather"].exists)

    app.terminate()
    app.launch()
    assertSunArc(in: app)
    XCTAssertEqual(app.buttons["today.environment.settings"].label, firstCity)
    openSettings(in: app)
    assertSwitch(copy("Weather", "מזג אוויר"), is: false, in: app)
    assertSwitch(copy("Live sky background", "רקע שמיים חי"), is: true, in: app)

    // The real Combine/delegate pipeline has its own six native regressions.
    // Here exercise the public UI clear -> same-query route without asserting
    // that XCTest's keystroke delivery occurred inside the 250 ms debounce.
    let search = citySearch(in: app)
    tap(search)
    search.typeText("Haifa, Israel")
    app.typeKey("a", modifierFlags: .command)
    app.typeText(XCUIKeyboardKey.delete.rawValue)
    let cleared = NSPredicate(format: "value == '' OR value == %@", copy("Search for a city", "חיפוש עיר"))
    XCTAssertEqual(XCTWaiter.wait(for: [
      XCTNSPredicateExpectation(predicate: cleared, object: search)
    ], timeout: 5), .completed)
    XCTAssertTrue(citySuggestion(names: ["Haifa", "חיפה"], in: app).waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.progressIndicators.firstMatch.waitForNonExistence(timeout: 5))
    selectOriginalCity(query: "Haifa, Israel", names: ["Haifa", "חיפה"], in: app)
    let replacementCity = app.buttons["today.environment.settings"].label
    XCTAssertNotEqual(replacementCity, firstCity)
    XCTAssertTrue(replacementCity.contains("Haifa") || replacementCity.contains("חיפה"))

    openSettings(in: app)
    setSwitch(copy("Weather", "מזג אוויר"), to: true, in: app)
    setSwitch(copy("Live sky background", "רקע שמיים חי"), to: false, in: app)
    closeSettings(in: app)
    app.terminate()
    app.launch()
    assertSunArc(in: app)
    XCTAssertEqual(app.buttons["today.environment.settings"].label, replacementCity)
    openSettings(in: app)
    assertSwitch(copy("Weather", "מזג אוויר"), is: true, in: app)
    assertSwitch(copy("Live sky background", "רקע שמיים חי"), is: false, in: app)
    let remove = removeCityButton(in: app)
    XCTAssertTrue(remove.waitForExistence(timeout: 5))
    tap(remove)
    XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
    closeSettings(in: app)

    app.terminate()
    app.launch()
    assertUnavailableSunTimes(in: app)
    XCTAssertEqual(app.buttons["today.environment.settings"].label, copy("Choose city", "בחירת עיר"))
    XCTAssertFalse(app.buttons["today.environment.weather"].exists)
    openSettings(in: app)
    XCTAssertFalse(removeCityButton(in: app).exists)
    assertSwitch(copy("Weather", "מזג אוויר"), is: true, in: app)
    assertSwitch(copy("Live sky background", "רקע שמיים חי"), is: false, in: app)
    closeSettings(in: app)
    attach(app, "Original city removal and independent weather and sky preferences survive restart")
  }

  @MainActor
  func testOriginalForecastAndSkyPreserveCalendarTasksAndHanlin() throws {
    continueAfterFailure = false
    let app = makeApp()
    app.launch()
    defer { app.terminate() }

    let title = uniqueTitle("Weather task", "משימת מזג אוויר")
    createTodayTask(title, in: app)
    let eventTitle = uniqueTitle("Weather calendar", "יומן מזג אוויר")
    createTimedCalendarEventForToday(eventTitle, in: app)
    openSettings(in: app)
    removeSelectedCityIfPresent(in: app)
    setSwitch(copy("Weather", "מזג אוויר"), to: true, in: app)
    setSwitch(copy("Live sky background", "רקע שמיים חי"), to: true, in: app)
    selectOriginalCity(query: "Jerusalem, Israel", names: ["Jerusalem", "ירושלים"], in: app)

    let forecast = app.buttons["today.environment.weather"]
    XCTAssertTrue(forecast.waitForExistence(timeout: 20),
                  "The original MET transport must supply a real unexpired forecast; provider failure is not success.")
    reveal(element("today.sun", in: app), in: app, towardTop: true)
    assertSunArc(in: app)
    let sun = element("today.sun", in: app)
    let realTimes = NSPredicate(format: "exists == true AND NOT (label CONTAINS %@)", "—")
    XCTAssertEqual(XCTWaiter.wait(for: [
      XCTNSPredicateExpectation(predicate: realTimes, object: sun)
    ], timeout: 20), .completed,
    "A live-provider pass requires actual Hebcal times; unavailable times remain a visible failure.")
    XCTAssertFalse(forecast.label.isEmpty)
    tap(forecast)
    let wind = app.descendants(matching: .any).matching(
      NSPredicate(format: "label BEGINSWITH %@", copy("Wind speed:", "מהירות רוח:"))).firstMatch
    XCTAssertTrue(wind.waitForExistence(timeout: 8), app.debugDescription)
    let closeForecast = app.buttons[copy("Close", "סגור")].firstMatch
    tap(closeForecast)
    XCTAssertTrue(wind.waitForNonExistence(timeout: 5))
    XCTAssertTrue(forecast.exists)
    assertSunArc(in: app)

    verifyOriginalScheduleEvent(eventTitle, in: app)
    openAndCloseOriginalHanlin(in: app)
    reveal(taskRow(title, in: app), in: app)
    XCTAssertTrue(taskRow(title, in: app).isHittable)
    attach(app, "Real forecast and original sky leave planner and Hanlin controls reachable")

    // Disable only the forecast control. The independently enabled original
    // sky must not obstruct the task or event actions below it.
    reveal(element("today.sun", in: app), in: app, towardTop: true)
    openSettings(in: app)
    setSwitch(copy("Weather", "מזג אוויר"), to: false, in: app)
    assertSwitch(copy("Live sky background", "רקע שמיים חי"), is: true, in: app)
    closeSettings(in: app)
    XCTAssertTrue(forecast.waitForNonExistence(timeout: 5))
    verifyOriginalScheduleEvent(eventTitle, in: app)
    reveal(taskRow(title, in: app), in: app)
    tap(taskRow(title, in: app))
    let detail = element("task.detail.title", in: app)
    XCTAssertTrue(detail.waitForExistence(timeout: 8), app.debugDescription)
    XCTAssertTrue(detail.label.contains(title) || (detail.value as? String)?.contains(title) == true)

    app.terminate()
    app.launch()
    assertSunArc(in: app)
    XCTAssertFalse(forecast.exists)
    verifyOriginalScheduleEvent(eventTitle, in: app)
    reveal(taskRow(title, in: app), in: app)
    XCTAssertTrue(taskRow(title, in: app).isHittable)
    attach(app, "Original task and calendar event persist with forecast disabled and sky enabled")
  }

  @MainActor
  private func makeApp() -> XCUIApplication {
    let language = ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] ?? "en"
    XCTAssertTrue(["en", "he"].contains(language))
    let app = XCUIApplication()
    app.launchArguments = [
      "-setupCompleted", "YES", "-lorvexOpenURL", "lorvex://tab/today",
      // Existing planner-clock fixture keeps New Event within this day. The
      // solar/weather adapter still uses its original real provider clock.
      "-lorvexPreviewNow", "11:20",
      "-AppleLanguages", "(\(language))", "-AppleLocale", language == "he" ? "he_IL" : "en_US",
      "-lorvex.hanlin.launcherStyle", "toolbarCapsule"
    ]
    app.launchEnvironment["LORVEX_CLOUD_SYNC"] = "off"
    return app
  }

  @MainActor
  private func copy(_ en: String, _ he: String) -> String {
    ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] == "he" ? he : en
  }

  @MainActor
  private func uniqueTitle(_ en: String, _ he: String) -> String {
    copy(en, he) + " " + UUID().uuidString.prefix(8)
  }

  @MainActor
  private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: identifier).firstMatch
  }

  @MainActor
  private func taskRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(
      format: "(identifier BEGINSWITH 'mobile.task.row.' OR identifier BEGINSWITH 'mobile.tasks.selectable.') AND label CONTAINS %@",
      title)).firstMatch
  }

  @MainActor
  private func assertSunArc(in app: XCUIApplication) {
    let sun = element("today.sun", in: app)
    XCTAssertTrue(sun.waitForExistence(timeout: 20), app.debugDescription)
    reveal(sun, in: app, towardTop: true)
    for _ in 0..<4 {
      if app.frame.contains(sun.frame) && app.buttons["today.environment.settings"].isHittable { break }
      app.swipeDown()
    }
    XCTAssertGreaterThan(sun.frame.width, 0)
    XCTAssertGreaterThan(sun.frame.height, 0)
    XCTAssertTrue(app.frame.contains(sun.frame), "The original SunArc must stay inside this actual window.")
    XCTAssertTrue(sun.label.contains(copy("Sunrise", "זריחה")), sun.label)
    XCTAssertTrue(sun.label.contains(copy("Sunset", "שקיעה")), sun.label)
    XCTAssertTrue(app.buttons["today.environment.settings"].isHittable)
  }

  @MainActor
  private func assertUnavailableSunTimes(in app: XCUIApplication) {
    assertSunArc(in: app)
    let sun = element("today.sun", in: app)
    XCTAssertTrue(sun.label.contains(copy("Sunrise —", "זריחה —")), sun.label)
    XCTAssertTrue(sun.label.contains(copy("Sunset —", "שקיעה —")), sun.label)
  }

  @MainActor
  private func openSettings(in app: XCUIApplication) {
    reveal(app.buttons["today.environment.settings"], in: app, towardTop: true)
    tap(app.buttons["today.environment.settings"])
    XCTAssertTrue(settingsNavigation(in: app).waitForExistence(timeout: 5), app.debugDescription)
    XCTAssertTrue(citySearch(in: app).waitForExistence(timeout: 5))
  }

  @MainActor
  private func settingsNavigation(in app: XCUIApplication) -> XCUIElement {
    app.navigationBars[copy("Today appearance", "תצוגת היום")]
  }

  @MainActor
  private func closeSettings(in app: XCUIApplication) {
    tap(settingsNavigation(in: app).buttons[copy("Done", "סיום")])
    XCTAssertTrue(settingsNavigation(in: app).waitForNonExistence(timeout: 5))
    assertSunArc(in: app)
  }

  @MainActor
  private func citySearch(in app: XCUIApplication) -> XCUIElement {
    app.textFields[copy("Search for a city", "חיפוש עיר")]
  }

  @MainActor
  private func citySuggestion(names: [String], in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(
      format: "(label CONTAINS[c] %@ OR label CONTAINS[c] %@) AND (label CONTAINS[c] 'Israel' OR label CONTAINS 'ישראל') AND identifier != 'today.environment.settings' AND NOT (label BEGINSWITH %@)",
      names[0], names[1], copy("Remove city — ", "הסרת עיר — "))).firstMatch
  }

  @MainActor
  private func selectOriginalCity(query: String, names: [String], in app: XCUIApplication) {
    let search = citySearch(in: app)
    tap(search)
    search.typeText(query)
    let suggestion = citySuggestion(names: names, in: app)
    XCTAssertTrue(suggestion.waitForExistence(timeout: 20),
                  "Apple Maps must return a genuine matching city. Preserve an unavailable-provider failure.")
    reveal(suggestion, in: app)
    tap(suggestion)
    XCTAssertTrue(settingsNavigation(in: app).waitForNonExistence(timeout: 20),
                  "The original MKLocalSearch/geocoder must resolve and save the selected city.")
    assertSunArc(in: app)
    let selected = app.buttons["today.environment.settings"].label
    XCTAssertTrue(names.contains(where: { selected.localizedCaseInsensitiveContains($0) }), selected)
  }

  @MainActor
  private func removeCityButton(in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", copy("Remove city — ", "הסרת עיר — "))).firstMatch
  }

  @MainActor
  private func removeSelectedCityIfPresent(in app: XCUIApplication) {
    let remove = removeCityButton(in: app)
    if remove.exists {
      reveal(remove, in: app)
      tap(remove)
      XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
    }
  }

  @MainActor
  private func setSwitch(_ title: String, to enabled: Bool, in app: XCUIApplication) {
    let control = app.switches[title]
    XCTAssertTrue(control.waitForExistence(timeout: 5), app.debugDescription)
    let expected = enabled ? "1" : "0"
    if control.value as? String != expected { tap(control) }
    assertSwitch(title, is: enabled, in: app)
  }

  @MainActor
  private func assertSwitch(_ title: String, is enabled: Bool, in app: XCUIApplication) {
    let control = app.switches[title]
    XCTAssertTrue(control.waitForExistence(timeout: 5))
    XCTAssertEqual(control.value as? String, enabled ? "1" : "0")
  }

  @MainActor
  private func createTodayTask(_ title: String, in app: XCUIApplication) {
    assertSunArc(in: app)
    let firstTitle = element("today.firstTask.title", in: app)
    if firstTitle.exists {
      reveal(firstTitle, in: app)
      firstTitle.tap()
      firstTitle.typeText(title)
      reveal(app.buttons["today.firstTask.add"], in: app)
      tap(app.buttons["today.firstTask.add"])
      XCTAssertTrue(firstTitle.waitForNonExistence(timeout: 10))
    } else {
      // The existing native Today acceptance uses this original capture/NLP
      // route to create a real planned task, rather than seeding a display row.
      let capture = app.buttons["tabBar.capture"].firstMatch
      tap(capture)
      let input = element("mobileCapture.title", in: app)
      tap(input)
      input.typeText(title + " today at 9am for 30 min")
      tap(app.buttons["mobileCapture.confirm"])
      XCTAssertTrue(input.waitForNonExistence(timeout: 10))
    }
    XCTAssertTrue(taskRow(title, in: app).waitForExistence(timeout: 10), app.debugDescription)
  }

  @MainActor
  private func createTimedCalendarEventForToday(_ title: String, in app: XCUIApplication) {
    tapTab(copy("Calendar", "לוח שנה"), in: app)
    let today = app.buttons["mobileCalendar.today"]
    if today.exists && today.isEnabled { tap(today) }
    tap(app.buttons["mobileCalendar.toolbarCreate"])
    let titleField = element("mobileCreateCalendarEvent.title", in: app)
    tap(titleField)
    titleField.typeText(title)
    setSwitchByIdentifier("mobileCreateCalendarEvent.allDay", to: false, in: app)
    XCTAssertTrue(element("mobileCreateCalendarEvent.start", in: app).exists)
    XCTAssertTrue(element("mobileCreateCalendarEvent.end", in: app).exists)
    tap(app.buttons["mobileCreateCalendarEvent.confirm"])
    XCTAssertTrue(titleField.waitForNonExistence(timeout: 10))
    tapTab(copy("Today", "היום"), in: app)
    assertSunArc(in: app)
  }

  @MainActor
  private func verifyOriginalScheduleEvent(_ title: String, in app: XCUIApplication) {
    let pane = element("today.schedulePane", in: app)
    let usesPane = pane.exists
    if usesPane {
      let strip = element("today.strip", in: app)
      XCTAssertTrue(strip.waitForExistence(timeout: 10), app.debugDescription)
      reveal(strip, in: app, towardTop: true)
      XCTAssertTrue(app.frame.contains(strip.frame))
    } else {
      reveal(app.buttons["today.schedule.open"], in: app, towardTop: true)
      tap(app.buttons["today.schedule.open"])
      XCTAssertTrue(element("today.schedule", in: app).waitForExistence(timeout: 6))
    }
    let event = app.buttons.matching(NSPredicate(
      format: "identifier == 'today.schedule.event' AND label CONTAINS %@", title)).firstMatch
    let earlier = app.buttons["today.schedule.earlier.toggle"]
    if !event.exists && earlier.exists { tap(earlier) }
    let surface = usesPane ? pane : element("today.schedule", in: app)
    reveal(event, in: surface)
    tap(event)
    let originalEditor = element("mobileEditCalendarEvent.title", in: app)
    XCTAssertTrue(originalEditor.waitForExistence(timeout: 8), app.debugDescription)
    XCTAssertEqual(originalEditor.value as? String, title)
    tap(app.buttons["mobileEditCalendarEvent.cancel"])
    XCTAssertTrue(originalEditor.waitForNonExistence(timeout: 5))
    if !usesPane { tap(app.buttons["today.schedule.done"]) }
    assertSunArc(in: app)
  }

  @MainActor
  private func setSwitchByIdentifier(_ identifier: String, to enabled: Bool, in app: XCUIApplication) {
    let control = app.switches[identifier]
    XCTAssertTrue(control.waitForExistence(timeout: 5))
    if control.value as? String != (enabled ? "1" : "0") { tap(control) }
    XCTAssertEqual(control.value as? String, enabled ? "1" : "0")
  }

  @MainActor
  private func openAndCloseOriginalHanlin(in app: XCUIApplication) {
    let launcher = app.buttons["hanlin-launcher-toolbar"]
    tap(launcher)
    let cancel = app.buttons["hanlin.model.cancel"]
    if cancel.waitForExistence(timeout: 3) { tap(cancel) }
    let input = element("hanlin-chat-input", in: app)
    XCTAssertTrue(input.waitForExistence(timeout: 10), app.debugDescription)
    XCTAssertFalse(app.buttons["hanlin.workspace.open"].exists)
    XCTAssertFalse(element("hanlin.dashboard", in: app).exists)
    tap(app.buttons["hanlin-presentation-close"])
    XCTAssertTrue(input.waitForNonExistence(timeout: 10))
    XCTAssertTrue(launcher.isHittable)
    assertSunArc(in: app)
  }

  @MainActor
  private func tapTab(_ title: String, in app: XCUIApplication) {
    let tab = app.tabBars.buttons[title].firstMatch
    tap(tab.exists ? tab : app.buttons[title].firstMatch)
  }

  @MainActor
  private func tap(_ element: XCUIElement) {
    XCTAssertTrue(element.waitForExistence(timeout: 8))
    XCTAssertEqual(XCTWaiter.wait(for: [
      XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
    ], timeout: 5), .completed, element.debugDescription)
    element.tap()
  }

  @MainActor
  private func reveal(_ element: XCUIElement, in surface: XCUIElement, towardTop: Bool = false) {
    for _ in 0..<4 {
      if element.exists && element.isHittable { break }
      if towardTop { surface.swipeDown() } else { surface.swipeUp() }
    }
    XCTAssertTrue(element.exists && element.isHittable, element.debugDescription)
  }

  @MainActor
  private func attach(_ app: XCUIApplication, _ name: String) {
    let image = XCTAttachment(screenshot: app.screenshot())
    image.name = name + " " + (ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] ?? "en")
    image.lifetime = .keepAlways
    add(image)
  }
}
