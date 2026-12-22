import XCTest

/// Post-quantum user key (ssh-mldsa44-ed25519), end to end in the simulator.
///
/// Makes the key through the Keychain screen and screenshots the sheet, the
/// list and the detail screen with the Secure Enclave note. The login itself
/// is covered by the live-sshd tests in PostQuantumKeyTests (port 2298).
final class PostQuantumKeyUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot()) // not the whole Mac screen
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPQ1GenerateKey() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Keychain")

        app.pick("Generate Post-Quantum Key…", from: "Add Key", or: "Add")

        let note = app.staticTexts["Why not the Secure Enclave?"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, "1-sheet")
        let label = app.textFields["Label"]
        label.hit()
        label.typeText("pq")
        let gen = app.buttons["generatePostQuantumKey"]
        gen.hit()
        // One click must do it: on the Mac, inline prediction used to eat it.
        XCTAssertTrue(gen.waitForNonExistence(timeout: 5), "Generate needed a second click")

        let row = app.staticTexts["pq"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        attach(app, "2-list")
        row.hit()
        XCTAssertTrue(app.staticTexts["Why not the Secure Enclave?"].waitForExistence(timeout: 5),
                      app.debugDescription)
        attach(app, "3-detail")
        // Leaves the public line on the clipboard (pbpaste on the Mac) for
        // the authorized_keys of the test sshd that testPQ2 logs in to.
        app.buttons["Copy Public Key"].hit()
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
            app.pick("New Host", from: "Add") // navigation bar on iPhone, window toolbar on Mac
            let label = app.textFields["Label"]
            XCTAssertTrue(label.waitForExistence(timeout: 5), app.debugDescription)
            label.hit(); label.typeText("pqhost")
            let addr = app.textFields["Address"]
            addr.hit(); addr.typeText("127.0.0.1")
            let port = app.textFields["Port"]
            port.hit()
            port.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "2298")
            attach(app, "p0-host")
            let newCreds = app.buttons["New Credentials"]
            if app.buttons["Dismiss Keyboard"].exists { app.buttons["Dismiss Keyboard"].hit() }
            for _ in 0..<6 where !(newCreds.exists && newCreds.isHittable) {
                let anchor = app.staticTexts["Connection"].firstMatch
                #if targetEnvironment(macCatalyst)
                anchor.scroll(byDeltaX: 0, deltaY: -300) // scroll wheel; no drag on the Mac
                #else
                let from = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -400)))
                #endif
            }
            newCreds.hit()
            let idLabel = app.textFields["Label"]
            XCTAssertTrue(idLabel.waitForExistence(timeout: 5), app.debugDescription)
            idLabel.hit(); idLabel.typeText("pqcreds")
            let user = app.textFields["Username"]
            user.hit(); user.typeText(ProcessInfo.processInfo.environment["PQ_USER"] ?? "john")
            app.segmentedControls.buttons["Key"].hit()
            let keyPicker = app.buttons.matching(
                NSPredicate(format: "label CONTAINS 'None' OR value CONTAINS 'None'")).firstMatch
            XCTAssertTrue(keyPicker.waitForExistence(timeout: 5), app.debugDescription)
            keyPicker.hit()
            let pqKey = app.option("pq")
            XCTAssertTrue(pqKey.waitForExistence(timeout: 5), app.debugDescription)
            pqKey.hit()
            attach(app, "p1-creds")
            app.navigationBars.buttons["Save"].hit()
            let idPicker = app.buttons.matching(NSPredicate(format:
                "(label CONTAINS 'Credentials' OR label CONTAINS 'None') AND NOT label CONTAINS 'New' AND label != 'Credentials'")).firstMatch
            XCTAssertTrue(idPicker.waitForExistence(timeout: 5), app.debugDescription)
            idPicker.hit()
            let item = app.option("pqcreds")
            XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
            item.hit()
            app.navigationBars.buttons["Save"].hit()
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.hit()
        // An alert on iPhone; on the Mac the same prompt is not reported as one.
        let accept = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Accept' OR title BEGINSWITH 'Accept'")).firstMatch
        // Only on the first login: after that the server is trusted.
        if accept.waitForExistence(timeout: 6) {
            accept.hit()
            XCTAssertTrue(accept.waitForNonExistence(timeout: 5), "host-key prompt still up")
        }
        let failed = app.staticTexts["Connection Failed"]
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, app.activityIndicators.firstMatch.exists, !failed.exists {
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 3)
        attach(app, "p2-connected")
        XCTAssertFalse(failed.exists, "connection failed: \(app.debugDescription)")
        // Themes can only be changed on a live session.
        XCTAssertTrue(app.buttons["Terminal Theme"].firstMatch.isEnabled, "not connected: \(app.debugDescription)")
    }
}
