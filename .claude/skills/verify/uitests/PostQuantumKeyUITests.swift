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

    /// Logs in through the app's own screens with the "pq" key from
    /// testPQ1GenerateKey. Needs the throwaway sshd on 2298 (SKILL.md) with
    /// that key's public line in its authorized_keys; the proof is sshd's
    /// "Accepted publickey ... MLDSA44-ED25519" log line plus the screenshot.
    func testPQ2LoginThroughHostEditor() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")
        let hostRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'pqhost'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) {
            app.navigationBars.buttons["Add"].tap()
            app.buttons["New Host"].tap()
            let label = app.textFields["Label"]
            XCTAssertTrue(label.waitForExistence(timeout: 5), app.debugDescription)
            label.tap(); label.typeText("pqhost")
            let addr = app.textFields["Address"]
            addr.tap(); addr.typeText("127.0.0.1")
            let port = app.textFields["Port"]
            port.tap()
            port.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "2298")
            attach(app, "p0-host")
            let newCreds = app.buttons["New Credentials"]
            if app.buttons["Dismiss Keyboard"].exists { app.buttons["Dismiss Keyboard"].tap() }
            for _ in 0..<6 where !(newCreds.exists && newCreds.isHittable) {
                let anchor = app.staticTexts["Connection"].firstMatch
                let from = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -400)))
            }
            newCreds.tap()
            let idLabel = app.textFields["Label"]
            XCTAssertTrue(idLabel.waitForExistence(timeout: 5), app.debugDescription)
            idLabel.tap(); idLabel.typeText("pqcreds")
            let user = app.textFields["Username"]
            user.tap(); user.typeText(ProcessInfo.processInfo.environment["PQ_USER"] ?? "john")
            app.segmentedControls.buttons["Key"].tap()
            let keyPicker = app.buttons.matching(
                NSPredicate(format: "label CONTAINS 'None' OR value CONTAINS 'None'")).firstMatch
            XCTAssertTrue(keyPicker.waitForExistence(timeout: 5), app.debugDescription)
            keyPicker.tap()
            let pqKey = app.buttons["pq"].firstMatch
            XCTAssertTrue(pqKey.waitForExistence(timeout: 5), app.debugDescription)
            pqKey.tap()
            attach(app, "p1-creds")
            app.navigationBars.buttons["Save"].tap()
            let idPicker = app.buttons.matching(NSPredicate(format:
                "(label CONTAINS 'Credentials' OR label CONTAINS 'None') AND NOT label CONTAINS 'New' AND label != 'Credentials'")).firstMatch
            XCTAssertTrue(idPicker.waitForExistence(timeout: 5), app.debugDescription)
            idPicker.tap()
            let item = app.buttons["pqcreds"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
            item.tap()
            app.navigationBars.buttons["Save"].tap()
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()
        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let failed = app.staticTexts["Connection Failed"]
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, app.activityIndicators.firstMatch.exists, !failed.exists {
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 3)
        attach(app, "p2-connected")
        XCTAssertFalse(failed.exists, "connection failed: \(app.debugDescription)")
    }
}
