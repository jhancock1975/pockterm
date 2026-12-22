#if targetEnvironment(macCatalyst)
import XCTest

/// The Mac App Store screenshots, in the language capture-mac-shots.py passes
/// in. The app runs with -demoData, so nothing stored on this Mac is shown.
final class MacShotsUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    override func setUpWithError() throws { continueAfterFailure = false }

    private func label(_ key: String) -> String { env["L_" + key] ?? "" }

    private func launch(live: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demoData", "YES", "-steadyCaret", "YES", "-ApplePersistenceIgnoreState", "YES",
                               "-AppleLanguages", "(\(env["SHOT_LANG"] ?? "en"))",
                               "-AppleLocale", env["SHOT_LOCALE"] ?? "en_US"]
        // AppKit takes the direction from the system's language, not from
        // -AppleLanguages; Xcode's right-to-left option passes these too.
        if ["ar", "he"].contains(env["SHOT_LANG"] ?? "") {
            app.launchArguments += ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"]
        }
        // The Simplified Chinese listing is what mainland China sees: no AI.
        if env["SHOT_LANG"] == "zh-Hans" { app.launchArguments += ["-storefrontOverride", "CHN"] }
        if live {
            for name in ["DEMO_KEY", "DEMO_USER", "DEMO_PORT", "DEMO_HOSTKEY"] {
                app.launchEnvironment[name] = env[name]
            }
        }
        app.launch()
        app.activate()
        Thread.sleep(forTimeInterval: 2.5)
        return app
    }

    private func shoot(_ app: XCUIApplication, _ name: String) {
        // Park the pointer where it hovers over nothing.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.95)).hover()
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func host(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    func testCaptureLibrary() {
        let app = launch(live: false)
        XCTAssertTrue(host(app, "aurora").waitForExistence(timeout: 10), app.debugDescription)
        shoot(app, "4-hosts")
        app.openTab(label("KEYCHAIN"))
        let key = app.staticTexts["MacBook"].firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5), app.debugDescription)
        shoot(app, "5-keys")
    }

    func testCaptureLive() {
        let app = launch(live: true)
        let row = host(app, "aurora")
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.click()
        let theme = app.buttons[label("THEME")].firstMatch
        XCTAssertTrue(theme.waitForExistence(timeout: 15), app.debugDescription)
        Thread.sleep(forTimeInterval: 4)
        shoot(app, "1-terminal")
        theme.click()
        Thread.sleep(forTimeInterval: 2)
        shoot(app, "2-themes")
        app.buttons[label("DONE")].firstMatch.click()
        Thread.sleep(forTimeInterval: 1.5)
        app.buttons[label("FILES")].firstMatch.click()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'package.json' OR value CONTAINS 'package.json'"))
            .firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        shoot(app, "3-files")
    }
}
#endif
