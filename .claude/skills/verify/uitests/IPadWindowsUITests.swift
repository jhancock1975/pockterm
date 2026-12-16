import XCTest

/// iPad only: a second window of the app must not fight the first for the
/// terminal. Needs the "mac" localhost host from testPhase2KeyboardFix.
final class IPadWindowsUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testSecondWindowGetsResumeBarNotTerminal() throws {
        let app = XCUIApplication()
        let quiescence = NSSelectorFromString("_setUsesQuiescenceWaiting:")
        if app.responds(to: quiescence) { app.perform(quiescence, with: nil) }
        app.launch()

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 10), app.debugDescription)
        hostRow.tap()
        let minimize = app.buttons["Minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 20), "terminal not up")
        sleep(3)
        shot(app, "w1-terminal-in-first-window")

        // Second window from the Home Screen icon's menu.
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = springboard.icons["pockterm"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10), springboard.debugDescription)
        icon.press(forDuration: 1.5)
        let newWindow = springboard.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'New Window'")).firstMatch
        if !newWindow.waitForExistence(timeout: 5) {
            print("SPRINGBOARD>>>\n\(springboard.debugDescription)\n<<<SPRINGBOARD")
            XCTFail("no New Window item in the icon menu")
            return
        }
        newWindow.tap()
        sleep(4)
        shot(app, "w2-after-new-window")
        print("WINDOWS>>>\(app.windows.count)<<<")
        print("TREE2>>>\n\(app.debugDescription)\n<<<TREE2")

        let pill = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Resume session'")).firstMatch
        let minimizeCount = app.buttons.matching(identifier: "Minimize").count
        print("MINIMIZE_COUNT>>>\(minimizeCount)<<<  PILL>>>\(pill.exists)<<<")
        XCTAssertLessThanOrEqual(minimizeCount, 1, "terminal presented in two windows")
        if pill.exists {
            pill.tap()
            sleep(3)
            shot(app, "w3-terminal-moved-to-this-window")
            XCTAssertTrue(minimize.waitForExistence(timeout: 5), "resume bar did not bring the terminal")
            XCTAssertFalse(app.staticTexts["Connection Failed"].exists, "session died moving windows")
        }
    }

    func testLandscapeTerminalAndLists() throws {
        let app = XCUIApplication()
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        shot(app, "l1-landscape-hosts")
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 10), app.debugDescription)
        hostRow.tap()
        XCTAssertTrue(app.buttons["Minimize"].waitForExistence(timeout: 20), "terminal not up")
        sleep(3)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        sleep(2)
        shot(app, "l2-landscape-terminal-keyboard")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shot(app, "l3-back-to-portrait")
        XCTAssertFalse(app.staticTexts["Connection Failed"].exists, "session died rotating")
    }

    /// Glasses on iPad: connect, then hold still so the runner can screenshot
    /// both displays (`simctl io <udid> screenshot --display=external`).
    func testGlassesHold() throws {
        let app = XCUIApplication()
        app.launch()
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 10), app.debugDescription)
        hostRow.tap()
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 20),
                      "not in glasses mode: \(app.debugDescription)")
        print("GLASSES_READY>>>")
        sleep(30)
        app.typeText("echo GLASSES-TYPED > /tmp/pockterm-glasses-ipad\n")
        sleep(30)
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
