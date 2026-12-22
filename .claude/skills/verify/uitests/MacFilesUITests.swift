#if targetEnvironment(macCatalyst)
import XCTest

/// Files on the Mac, opened from the "pqhost" row that PostQuantumKeyUITests
/// makes. Run testSFTPOff against the sshd on 2298 as SKILL.md sets it up (no
/// sftp subsystem), testSFTPOn after adding `Subsystem sftp internal-sftp`.
final class MacFilesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openFiles() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")
        let host = app.buttons.matching(NSPredicate(format: "label CONTAINS 'pqhost'")).firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 5), app.debugDescription)
        host.rightClick()
        let browse = app.option("Browse Files")
        XCTAssertTrue(browse.waitForExistence(timeout: 5), app.debugDescription)
        browse.click()
        return app
    }

    func testListTabs() {
        let app = XCUIApplication()
        app.launch()
        for tab in ["Connections", "Snippets", "Keychain", "Forwarding"] { app.openTab(tab); attach(app, tab) }
    }

    /// The window title goes while a terminal covers the window, and comes
    /// back with the screen under it, along with that screen's toolbar buttons.
    func testToolbarReturnsAfterTerminal() {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'pqhost'")).firstMatch.click()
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
        let app = openFiles()
        let message = app.staticTexts.matching(NSPredicate(format:
            "label CONTAINS 'offer file transfer (SFTP)' OR value CONTAINS 'offer file transfer (SFTP)'")).firstMatch
        let shown = message.waitForExistence(timeout: 10)
        attach(app, "files-off")
        XCTAssertTrue(shown, app.debugDescription)
    }

    func testSFTPOn() {
        let app = openFiles()
        // The home directory always has a parent row.
        let up = app.buttons.matching(NSPredicate(format: "label CONTAINS '..'")).firstMatch
        let shown = up.waitForExistence(timeout: 15)
        // A real home folder is listed: assert, but keep no picture of it.
        XCTAssertTrue(shown, "no listing")
    }
}
#endif
