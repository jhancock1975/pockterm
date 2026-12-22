#if targetEnvironment(macCatalyst)
import XCTest

/// Makes a Secure Enclave key and logs in with it, on -demoData. The sensor
/// is faked (-fakeBiometry, Biometry.swift), so no one has to be there; the
/// key and its signatures come from the Mac's real enclave. The host side
/// authorizes whatever public key lands on the clipboard (SKILL.md).
final class MacEnclaveUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testMakeAndUse() {
        run(answers: "accept,accept")
    }

    /// Cancelling at the login says so, and never reaches the server.
    func testCancelAtLogin() {
        run(answers: "accept,cancel", loginFails: "Touch ID was cancelled, so the key wasn't used.")
    }

    /// A finger enrolled since the key was made.
    func testFingersChanged() {
        run(answers: "accept,changed", loginFails: "This Secure Enclave key can't be used any more.")
    }

    func testNoTouchID() {
        let app = XCUIApplication()
        app.launchArguments = ["-demoData", "YES", "-fakeBiometry", "unavailable"]
        app.launch()
        app.activate()
        app.openTab("Keychain")
        app.pick("Generate Secure Enclave Key…", from: "Add Key", or: "Add")
        XCTAssertTrue(app.textFields["Label"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.control("Generate").click()
        XCTAssertTrue(text(app, "need Face ID or Touch ID").waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "no-touch-id")
    }

    private func text(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", part, part)).firstMatch
    }

    private func run(answers: String, loginFails message: String? = nil) {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launchArguments = ["-demoData", "YES", "-steadyCaret", "YES", "-fakeBiometry", answers]
        app.launchEnvironment = ["DEMO_KEY": "unused", "DEMO_USER": env["DEMO_USER"] ?? "",
                                 "DEMO_PORT": "2299", "DEMO_HOSTKEY": env["DEMO_HOSTKEY"] ?? ""]
        app.launch()
        app.activate()
        app.openTab("Keychain")
        app.pick("Generate Secure Enclave Key…", from: "Add Key", or: "Add")
        let label = app.textFields["Label"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), app.debugDescription)
        label.click()
        label.typeText("touch")
        attach(app, "1-generate")
        app.control("Generate").click()
        let made = app.staticTexts["touch"].firstMatch
        let ok = made.waitForExistence(timeout: 10)
        attach(app, "2-made")
        XCTAssertTrue(ok, "no key was made\n\(app.debugDescription)")
        made.click()
        let copy = app.buttons["Copy Public Key"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "3-detail")
        copy.click()
        Thread.sleep(forTimeInterval: 4)

        app.openTab("Connections")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Credentials' OR title == 'Credentials'"))
            .firstMatch.click()
        let demo = app.descendants(matching: .any).matching(NSPredicate(format:
            "label BEGINSWITH 'demo' OR value BEGINSWITH 'demo'")).firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 5), app.debugDescription)
        demo.click()
        let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS 'None' OR value CONTAINS 'None' OR title CONTAINS 'None'")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5), app.debugDescription)
        picker.click()
        let item = app.option("touch")
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.click()
        app.control("Save").click()
        Thread.sleep(forTimeInterval: 1)
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hosts' AND elementType != %d",
            XCUIElement.ElementType.staticText.rawValue)).firstMatch.click()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'aurora'")).firstMatch.click()
        let theme = app.buttons["Terminal Theme"].firstMatch
        XCTAssertTrue(theme.waitForExistence(timeout: 10), app.debugDescription)
        let failed = app.staticTexts["Connection Failed"].firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !theme.isEnabled, !failed.exists { Thread.sleep(forTimeInterval: 0.5) }
        let connected = theme.isEnabled
        Thread.sleep(forTimeInterval: 2)
        attach(app, "4-connected")
        if let message {
            XCTAssertFalse(connected, "logged in after the check failed")
            XCTAssertTrue(text(app, message).exists, app.debugDescription)
            return
        }
        XCTAssertTrue(connected, "never connected\n\(app.debugDescription)")
    }
}
#endif
