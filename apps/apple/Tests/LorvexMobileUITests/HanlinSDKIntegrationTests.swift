import UIKit
import XCTest

/// One real-host acceptance path. The existing agent tests cover native tool
/// execution/consent; this test mounts the SDK in the shipping Lorvex app.
final class HanlinSDKIntegrationTests: XCTestCase {
    @MainActor
    func testOriginalComposerInsideLorvex() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-setupCompleted", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let open = app.buttons["hanlin-launcher-floating"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        let settings = app.navigationBars["Hanlin model settings"]
        if settings.waitForExistence(timeout: 3) { settings.buttons["Cancel"].tap() }
        let editor = app.textViews["hanlin-chat-input"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(editor.isHittable)
        assertOriginalHeaderDirection(app, rightToLeft: false)
        attach(app, "Lorvex - original Hanlin Composer")

        editor.tap()
        editor.typeText("Plan this week\nKeep time for reading and rest.")
        XCTAssertTrue((editor.value as? String)?.contains("Keep time for reading") == true)
        XCTAssertTrue(app.buttons["hanlin.composer.send"].isEnabled)
        attach(app, "Lorvex - native multiline draft and keyboard")

        let menu = app.buttons["hanlin-composer-general-menu"]
        XCTAssertTrue(menu.isHittable)
        menu.tap()
        let tools = app.buttons["hanlin.composer.tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 5))
        tools.tap()
        XCTAssertTrue(app.otherElements["hanlin.composer.toolCatalog"].waitForExistence(timeout: 5))
        attach(app, "Lorvex - original Morph panel and real host tools")
        app.buttons["composer-toolbar-close"].tap()
        XCTAssertTrue((editor.value as? String)?.contains("Plan this week") == true)
        app.buttons["hanlin-presentation-close"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        if settings.waitForExistence(timeout: 2) { settings.buttons["Cancel"].tap() }
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(editor.isHittable)
        attach(app, "Lorvex - reopened actual assistant")

        menu.tap()
        XCTAssertTrue(tools.waitForExistence(timeout: 5))
        app.buttons["hanlin.composer.model"].tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["composer-toolbar-close"].waitForNonExistence(timeout: 5),
                      "Model settings must return to the collapsed original composer.")
        XCTAssertTrue((editor.value as? String)?.contains("Plan this week") == true)
        attach(app, "Lorvex - model settings return preserves the original draft")
    }

    @MainActor
    func testHebrewCloudAndChatGPTSettings() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-setupCompleted", "YES", "-AppleLanguages", "(he)", "-AppleLocale", "he_IL"]
        app.launch()
        let open = app.buttons["hanlin-launcher-floating"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        let cancel = app.buttons["hanlin.model.cancel"]
        if cancel.waitForExistence(timeout: 3) { cancel.tap() }
        let close = app.buttons["hanlin-presentation-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertEqual(close.label, "סגירה")
        assertOriginalHeaderDirection(app, rightToLeft: true)
        attach(app, "Lorvex - Hebrew RTL assistant")
        let menu = app.buttons["hanlin-composer-general-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let mcp = app.buttons["hanlin.composer.mcp"]
        XCTAssertTrue(mcp.waitForExistence(timeout: 5))
        mcp.tap()
        XCTAssertTrue(app.navigationBars["ענן Lorvex"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["לא מחובר"].exists)
        XCTAssertTrue(app.buttons["lorvex.cloud.sign-in"].exists)
        XCTAssertEqual(app.buttons["lorvex.cloud.sign-in"].label, "התחברות")
        XCTAssertTrue(app.textFields["lorvex.cloud.email"].exists)
        XCTAssertTrue(app.secureTextFields["lorvex.cloud.password"].exists)
        attach(app, "Lorvex - Hebrew RTL cloud account")
        app.buttons["סיום"].tap()
        XCTAssertTrue(app.buttons["composer-toolbar-close"].waitForNonExistence(timeout: 5),
                      "Cloud settings must return to the collapsed original composer.")
        app.buttons["hanlin.composer.model"].tap()
        XCTAssertTrue(app.navigationBars["הגדרות מודל Hanlin"].waitForExistence(timeout: 5))
        attach(app, "Lorvex - Hebrew provider settings")
        let provider = app.buttons["hanlin.model.provider"]
        XCTAssertTrue(provider.waitForExistence(timeout: 5))
        provider.tap()
        let chatGPT = app.buttons["חשבון ChatGPT"]
        XCTAssertTrue(chatGPT.waitForExistence(timeout: 5))
        chatGPT.tap()
        let manage = app.buttons["hanlin.chatgpt.settings"]
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        XCTAssertTrue(app.navigationBars["חשבון ChatGPT"].waitForExistence(timeout: 5))
        let add = app.buttons["chatgpt.accounts.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        attach(app, "Lorvex - Hebrew ChatGPT account management")
        XCTAssertTrue(waitUntilHittable(add), elementState(add))
    }

    @MainActor
    func testMCPConnectionUsesCloudAccount() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-setupCompleted", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let open = app.buttons["hanlin-launcher-floating"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        let cancel = app.buttons["hanlin.model.cancel"]
        if cancel.waitForExistence(timeout: 3) { cancel.tap() }
        let menu = app.buttons["hanlin-composer-general-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let mcp = app.buttons["hanlin.composer.mcp"]
        XCTAssertTrue(mcp.waitForExistence(timeout: 5))
        mcp.tap()
        XCTAssertTrue(app.navigationBars["Lorvex Cloud"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["lorvex.cloud.email"].exists)
        XCTAssertTrue(app.secureTextFields["lorvex.cloud.password"].exists)
        XCTAssertTrue(app.buttons["lorvex.cloud.sign-in"].exists)
        XCTAssertFalse(app.buttons["Pair this iPad with ChatGPT"].exists)
        XCTAssertFalse(app.staticTexts["One-time pairing code"].exists)
        attach(app, "Lorvex - MCP opens the Cloud account without pairing")
    }

    @MainActor
    func testChatGPTSignInCanBeCancelledAndRestarted() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-setupCompleted", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let open = app.buttons["hanlin-launcher-floating"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        let settings = app.navigationBars["Hanlin model settings"]
        if !settings.waitForExistence(timeout: 3) { app.buttons["hanlin.composer.model"].tap() }
        let provider = app.buttons["hanlin.model.provider"]
        XCTAssertTrue(provider.waitForExistence(timeout: 5))
        provider.tap()
        app.buttons["ChatGPT account"].tap()
        app.buttons["hanlin.chatgpt.settings"].tap()
        let add = app.buttons["chatgpt.accounts.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))

        // Exercise the actual loopback listener and official authorization page.
        // No account credentials or consent are supplied by this acceptance test.
        for attempt in 0..<2 {
            attach(app, "Lorvex - ChatGPT account before sign-in")
            _ = waitUntilHittable(add)
            print("LORVEX_UI add[\(attempt)]: \(elementState(add))")
            add.tap()
            let browser = app.otherElements["chatgpt.authorization.browser"]
            XCTAssertTrue(browser.waitForExistence(timeout: 15))
            let close = browser.buttons["Close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            print("LORVEX_UI browser[\(attempt)]: \(elementState(browser))")
            print("LORVEX_UI close[\(attempt)]: \(elementState(close))")
            XCTAssertTrue(waitUntilHittable(close), elementState(close))
            XCTAssertEqual(close.identifier, "Close")
            let ownership = XCTAttachment(string: try closeControlHierarchy(in: app))
            ownership.name = "ChatGPT Close control ownership (redacted)"
            ownership.lifetime = .keepAlways
            self.add(ownership)
            // Safari's remote AX hit point selected the 10% corner of its
            // rounded Close control. Touch the observed native control center.
            XCTAssertTrue(app.frame.contains(close.frame))
            close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let closedWithinDeadline = browser.waitForNonExistence(timeout: 5)
            XCTAssertTrue(closedWithinDeadline)
            attach(app, "Lorvex - account after ChatGPT sign-in cancellation")
            print("LORVEX_UI after cancel: account=\(app.navigationBars["ChatGPT account"].exists) add=\(elementState(add))")
            XCTAssertTrue(app.staticTexts["Sign-in cancelled"].waitForExistence(timeout: 5))
            XCTAssertTrue(add.isEnabled)
        }
        attach(app, "Lorvex - official ChatGPT sign-in cancelled and restarted")
    }

    @MainActor
    func testOriginalHanlinLauncherModesAndDraftHandoff() throws {
        continueAfterFailure = false
        let language = ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] ?? "en"
        XCTAssertTrue(["en", "he"].contains(language))
        let rightToLeft = language == "he"
        for (style, identifier) in [
            ("toolbarCapsule", "hanlin-launcher-toolbar"),
            ("floatingCapsule", "hanlin-launcher-floating"),
            ("quickComposer", "hanlin-launcher-quick")
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["-setupCompleted", "YES", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", rightToLeft ? "he_IL" : "en_US",
                                   "-lorvex.hanlin.launcherStyle", style]
            app.launchEnvironment["LORVEX_CLOUD_SYNC"] = "off"
            app.launch()
            let launch = app.buttons[identifier].firstMatch
            XCTAssertTrue(launch.waitForExistence(timeout: 20), style)
            XCTAssertTrue(launch.isHittable)
            XCTAssertEqual(app.buttons.matching(identifier: identifier).count, 1)
            XCTAssertFalse(app.buttons["hanlin.model.cancel"].exists,
                           "A closed original launcher must not mount model settings.")
            launch.tap()
            if style == "quickComposer" {
                let quick = app.textFields["hanlin-quick-field"]
                XCTAssertTrue(quick.waitForExistence(timeout: 5))
                XCTAssertTrue(app.buttons["hanlin-quick-send"].exists)
                // Open the chat from the actual SDK quick field; never send to a paid provider.
                let ask = app.buttons[rightToLeft ? "שאל את Hanlin" : "Ask Hanlin"].firstMatch
                XCTAssertTrue(ask.isHittable)
                ask.tap()
            }
            let cancelModel = app.buttons["hanlin.model.cancel"]
            if cancelModel.waitForExistence(timeout: 5) { cancelModel.tap() }
            let close = app.buttons["hanlin-presentation-close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["hanlin.workspace.open"].exists)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "hanlin.dashboard").firstMatch.exists)
            let draft = app.descendants(matching: .any).matching(identifier: "hanlin-chat-input").firstMatch
            XCTAssertTrue(draft.waitForExistence(timeout: 10))
            draft.tap()
            let draftText = rightToLeft ? "טיוטה נשמרת 123" : "Draft preserved 123"
            draft.typeText(draftText)
            XCTAssertTrue((draft.value as? String)?.contains(draftText) == true)
            let switcher = app.buttons["hanlin-presentation-switch"]
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCTAssertTrue(switcher.waitForExistence(timeout: 5), "Regular iPad must offer the original inspector switch")
                switcher.tap()
                let inspector = app.descendants(matching: .any).matching(identifier: "hanlin-native-inspector").firstMatch
                XCTAssertTrue(inspector.waitForExistence(timeout: 10))
                XCTAssertTrue((draft.value as? String)?.contains(draftText) == true)
                XCTAssertTrue(switcher.waitForExistence(timeout: 5))
                switcher.tap()
                XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "hanlin-native-sheet").firstMatch.waitForExistence(timeout: 10))
                XCTAssertTrue((draft.value as? String)?.contains(draftText) == true)
            } else {
                XCTAssertFalse(switcher.exists, "Compact phone must remain in the native sheet")
            }
            let evidence = XCTAttachment(screenshot: app.screenshot())
            evidence.name = "Original Hanlin " + style + " " + language
            evidence.lifetime = .keepAlways
            add(evidence)
            close.tap()
            XCTAssertTrue(launch.waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testOriginalToolbarLauncherSurvivesTaskNavigation() throws {
        continueAfterFailure = false
        let language = ProcessInfo.processInfo.environment["LORVEX_TEST_LANGUAGE"] ?? "en"
        XCTAssertTrue(["en", "he"].contains(language))
        let rightToLeft = language == "he"
        let app = XCUIApplication()
        app.launchArguments = [
            "-setupCompleted", "YES", "-AppleLanguages", "(\(language))",
            "-AppleLocale", rightToLeft ? "he_IL" : "en_US",
            "-lorvex.hanlin.launcherStyle", "toolbarCapsule"
        ]
        app.launchEnvironment["LORVEX_CLOUD_SYNC"] = "off"
        app.launch()

        for stage in ["today", "tasks", "workspace"] {
            if stage == "tasks" {
                let title = rightToLeft ? "משימות" : "Tasks"
                let tab = app.tabBars.buttons[title].firstMatch
                if tab.waitForExistence(timeout: 15) {
                    XCTAssertTrue(tab.isHittable)
                    tab.tap()
                } else {
                    let tab = app.buttons[title].firstMatch
                    XCTAssertTrue(tab.waitForExistence(timeout: 5))
                    XCTAssertTrue(tab.isHittable)
                    tab.tap()
                }
            } else if stage == "workspace" {
                let open = app.buttons["lorvex.visual.open"]
                XCTAssertTrue(open.waitForExistence(timeout: 10))
                XCTAssertTrue(open.isHittable)
                open.tap()
                XCTAssertTrue(app.buttons["task-workspace.create"].waitForExistence(timeout: 15))
            }

            let launcher = app.buttons["hanlin-launcher-toolbar"].firstMatch
            XCTAssertTrue(launcher.waitForExistence(timeout: 20), stage)
            XCTAssertEqual(app.buttons.matching(identifier: "hanlin-launcher-toolbar").count, 1, stage)
            XCTAssertTrue(launcher.isHittable, stage)
            XCTAssertTrue(app.frame.contains(launcher.frame), stage)
            XCTAssertFalse(app.buttons["hanlin.model.cancel"].exists,
                           "A closed toolbar must not mount model settings.")
            attach(app, "Original Hanlin toolbar on " + stage + " " + language)
        }

        app.buttons["hanlin-launcher-toolbar"].tap()
        let cancelModel = app.buttons["hanlin.model.cancel"]
        if cancelModel.waitForExistence(timeout: 5) { cancelModel.tap() }
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(identifier: "hanlin-native-sheet").firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["hanlin.workspace.open"].exists)
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "hanlin.dashboard").firstMatch.exists)
        let close = app.buttons["hanlin-presentation-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        let launcher = app.buttons["hanlin-launcher-toolbar"]
        XCTAssertTrue(launcher.waitForExistence(timeout: 10))
        XCTAssertTrue(launcher.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "hanlin-launcher-toolbar").count, 1)
        XCTAssertTrue(app.buttons["task-workspace.create"].exists)
        attach(app, "Original Hanlin toolbar returns to the same workspace " + language)
        app.terminate()
    }

    @MainActor
    private func assertOriginalHeaderDirection(_ app: XCUIApplication, rightToLeft: Bool) {
        // The original SDK header is a semantic HStack, not the retired host
        // navigation bar. Verify both sides mirror, with visible native controls.
        let panel = app.descendants(matching: .any).matching(identifier: "hanlin-native-sheet").firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let close = panel.buttons["hanlin-presentation-close"]
        let title = panel.staticTexts["Hanlin"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(close.isHittable)
        let geometry = XCTAttachment(string: "viewport=\(app.frame) panel=\(panel.frame) close=\(close.frame) title=\(title.frame)")
        geometry.name = "Original header geometry " + (rightToLeft ? "RTL" : "LTR")
        geometry.lifetime = .keepAlways
        add(geometry)
        attach(app, "Lorvex - original header " + (rightToLeft ? "RTL" : "LTR"))
        // The header's AX container is structural. Verify the original control
        // stays in the actual visible viewport while both semantic sides mirror.
        XCTAssertTrue(app.frame.contains(close.frame))
        if rightToLeft {
            XCTAssertLessThan(close.frame.midX, panel.frame.midX)
            XCTAssertGreaterThan(title.frame.midX, panel.frame.midX)
        } else {
            XCTAssertGreaterThan(close.frame.midX, panel.frame.midX)
            XCTAssertLessThan(title.frame.midX, panel.frame.midX)
        }
    }

    @MainActor
    private func closeControlHierarchy(in app: XCUIApplication) throws -> String {
        // Retain only control ownership, never web labels, values, or OAuth URLs.
        let safeIdentifiers: Set<String> = [
            "Close", "hanlin-presentation-close", "chatgpt.authorization.browser",
            "com.itorah.lorvex", "com.apple.SafariViewService", "com.apple.mobilesafari"
        ]
        var paths: [String] = []
        @MainActor func visit(_ node: any XCUIElementSnapshot, path: [String]) {
            let identifier = safeIdentifiers.contains(node.identifier) ? node.identifier : "<redacted>"
            let next = path + ["\(node.elementType) id=\(identifier) frame=\(node.frame)"]
            if node.elementType == .button,
               node.identifier == "Close" || node.identifier == "hanlin-presentation-close" {
                paths.append(next.joined(separator: " > "))
            }
            for child in node.children { visit(child, path: next) }
        }
        visit(try app.snapshot(), path: [])
        return paths.joined(separator: "\n")
    }

    @MainActor
    private func waitUntilHittable(_ element: XCUIElement) -> Bool {
        let predicate = NSPredicate(format: "hittable == true")
        return XCTWaiter.wait(for: [
            XCTNSPredicateExpectation(predicate: predicate, object: element)
        ], timeout: 5) == .completed
    }

    @MainActor
    private func elementState(_ element: XCUIElement) -> String {
        guard element.exists else { return "absent" }
        return "id=\(element.identifier) label=\(element.label) frame=\(element.frame) enabled=\(element.isEnabled) hittable=\(element.isHittable)"
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
