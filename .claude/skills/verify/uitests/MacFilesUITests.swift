#if targetEnvironment(macCatalyst)
import XCTest

/// Files and the terminal on the Mac, on -demoData against the throwaway
/// servers scripts/test-mac starts: 2299 with SFTP, 2298 without.
final class MacFilesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func launch(port: String = "2299") -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launchArguments = ["-demoData", "YES", "-steadyCaret", "YES"]
        app.launchEnvironment = ["DEMO_KEY": env["DEMO_KEY"] ?? "", "DEMO_USER": env["DEMO_USER"] ?? "",
                                 "DEMO_PORT": port, "DEMO_HOSTKEY": env["DEMO_HOSTKEY"] ?? ""]
        app.launch()
        app.activate()
        return app
    }

    private func aurora(_ app: XCUIApplication) -> XCUIElement {
        let host = app.buttons.matching(NSPredicate(format: "label CONTAINS 'aurora'")).firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 10), app.debugDescription)
        return host
    }

    private func openFiles(port: String) -> XCUIApplication {
        let app = launch(port: port)
        let host = aurora(app)
        host.rightClick()
        let browse = app.option("Browse Files")
        XCTAssertTrue(browse.waitForExistence(timeout: 5), app.debugDescription)
        browse.click()
        return app
    }

    /// The window title goes while a terminal covers the window, and comes
    /// back with the screen under it, along with that screen's toolbar buttons.
    func testToolbarReturnsAfterTerminal() {
        let app = launch()
        aurora(app).click()
        let minimize = app.buttons["Minimize"].firstMatch
        XCTAssertTrue(minimize.waitForExistence(timeout: 10), app.debugDescription)
        attach(app, "terminal")
        minimize.click()
        let search = app.searchFields.firstMatch
        let back = search.waitForExistence(timeout: 8)
        attach(app, "after")
        XCTAssertTrue(back, "the toolbar did not come back")
        app.pick("New Host", from: "Add")
        XCTAssertTrue(app.textFields["Address"].waitForExistence(timeout: 5), "Add does nothing")
    }

    func testSFTPOff() {
        let app = openFiles(port: "2298")
        let message = app.staticTexts.matching(NSPredicate(format:
            "label CONTAINS 'offer file transfer (SFTP)' OR value CONTAINS 'offer file transfer (SFTP)'")).firstMatch
        let shown = message.waitForExistence(timeout: 10)
        attach(app, "files-off")
        XCTAssertTrue(shown, app.debugDescription)
    }

    func testSFTPOn() {
        let app = openFiles(port: "2299")
        let file = app.staticTexts.matching(NSPredicate(format:
            "label CONTAINS 'package.json' OR value CONTAINS 'package.json'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 15), app.debugDescription)
        attach(app, "files-on")
    }
}
#endif
