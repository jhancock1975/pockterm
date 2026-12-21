import XCTest

/// Post-quantum user key (ssh-mldsa44-ed25519), end to end in the simulator.
///
/// Makes the key through the Keychain screen and screenshots the sheet, the
/// list and the detail screen with the Secure Enclave note. The login itself
/// is covered by the live-sshd tests in PostQuantumKeyTests (port 2298).
final class PostQuantumKeyUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPQ1GenerateKey() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Keychain")

        app.navigationBars.buttons.firstMatch.tap() // the + button
        let item = app.buttons["Generate Post-Quantum Key…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.tap()

        let note = app.staticTexts["Why not the Secure Enclave? Blame Apple."]
        XCTAssertTrue(note.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "1-sheet")
        let label = app.textFields["Label"]
        label.tap()
        label.typeText("pq")
        app.buttons["generatePostQuantumKey"].tap()

        let row = app.staticTexts["pq"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        attach(app, "2-list")
        row.tap()
        XCTAssertTrue(app.staticTexts["Why not the Secure Enclave? Blame Apple."].waitForExistence(timeout: 5),
                      app.debugDescription)
        attach(app, "3-detail")
    }
}
