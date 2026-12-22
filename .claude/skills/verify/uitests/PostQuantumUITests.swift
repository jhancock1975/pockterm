#if !targetEnvironment(macCatalyst) // iPhone/iPad gestures and simulator hooks
import XCTest

/// Post-quantum key exchange, end to end in the simulator.
///
/// Positive case: the Mac's own sshd (OpenSSH 10.x) negotiates
/// mlkem768x25519-sha256. Negative cases: a throwaway sshd on 127.0.0.1:2297
/// restricted to `KexAlgorithms curve25519-sha256` (see scripts/pq-test-sshd).
/// Needs the "mac" host and "john" credentials already in the app, as the
/// other driver tests do.
final class PostQuantumUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func hostRow(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ", \(label), ")).firstMatch
    }

    /// The host's row, scrolling the list until it is on screen: rows below the
    /// fold are not in the accessibility tree.
    private func findRow(_ app: XCUIApplication, _ label: String, patience: TimeInterval = 3) -> XCUIElement? {
        let row = hostRow(app, label)
        _ = row.waitForExistence(timeout: patience)
        for _ in 0..<6 {
            if let hit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ", \(label), "))
                .allElementsBoundByIndex.first(where: { $0.isHittable }) { return hit }
            app.swipeUp()
        }
        return nil
    }

    /// Adds a host on localhost with the existing "john" credentials.
    private func addHost(_ app: XCUIApplication, label: String, port: String, requirePQ: Bool) throws {
        app.openTab("Connections")
        if findRow(app, label, patience: 2) != nil { return }
        for _ in 0..<6 { app.swipeDown() }
        app.navigationBars.buttons["Add"].tap()
        app.buttons["New Host"].tap()
        let labelField = app.textFields["Label"]
        XCTAssertTrue(labelField.waitForExistence(timeout: 5), app.debugDescription)
        labelField.tap(); labelField.typeText(label)
        let addr = app.textFields["Address"]
        addr.tap(); addr.typeText("localhost")
        let portField = app.textFields["Port"]
        portField.tap()
        let current = (portField.value as? String) ?? "22"
        portField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        portField.typeText(port)
        if app.buttons["Dismiss Keyboard"].exists { app.buttons["Dismiss Keyboard"].tap() }

        let credPicker = app.buttons.matching(NSPredicate(format:
            "(label CONTAINS 'Credentials' OR label CONTAINS 'None') AND NOT label CONTAINS 'New' AND label != 'Credentials'")).firstMatch
        scrollTo(credPicker, in: app)
        credPicker.tap()
        let john = app.buttons["john"].firstMatch
        XCTAssertTrue(john.waitForExistence(timeout: 5), app.debugDescription)
        john.tap()

        if requirePQ {
            let toggle = app.switches["host-require-pq"]
            scrollTo(toggle, in: app)
            XCTAssertTrue(toggle.isEnabled, "Require Post-quantum is disabled on iOS 26")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            XCTAssertEqual(toggle.value as? String, "1", "Require Post-quantum did not switch on")
        }
        app.navigationBars.buttons["Save"].tap()
        XCTAssertNotNil(findRow(app, label), app.debugDescription)
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        let anchor = app.staticTexts["Connection"].firstMatch
        for _ in 0..<10 where !(element.exists && element.isHittable) {
            let from = anchor.exists
                ? anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
                : app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -300)))
        }
    }

    private func connect(_ app: XCUIApplication, _ label: String) {
        app.openTab("Connections")
        guard let target = findRow(app, label, patience: 5) else {
            return XCTFail("no row for \(label)\n\(app.debugDescription)")
        }
        target.tap()
        let alert = app.alerts["Verify Host Key"]
        if alert.waitForExistence(timeout: 10) {
            alert.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
    }

    private func closeSessionAndMinimize(_ app: XCUIApplication) {
        let minimize = app.buttons["Minimize"]
        if minimize.waitForExistence(timeout: 3) { minimize.tap() }
    }

    private func auditRow(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.staticTexts["pq-audit-\(label)"].firstMatch
    }

    /// The badge's pop-up closes with a tap outside it.
    private func dismissPopover(_ app: XCUIApplication) {
        XCTAssertTrue(app.otherElements["pq-info-popover"].exists, app.debugDescription)
        let region = app.otherElements["PopoverDismissRegion"]
        if region.exists { region.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap() }
        XCTAssertTrue(app.otherElements["pq-info-popover"].waitForNonExistence(timeout: 3), app.debugDescription)
    }

    private func openAudit(_ app: XCUIApplication) {
        app.openTab("Settings")
        let link = app.buttons["settings-post-quantum"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), app.debugDescription)
        link.tap()
    }

    /// (a) and (b): the Mac's sshd is post-quantum. The badge appears, its
    /// pop-up names the algorithm, and the audit lists the host as post-quantum.
    func testPostQuantumBadgeAndAudit() throws {
        let app = XCUIApplication()
        app.launch()
        // Its own host: the harness's "mac" host may have Use Mosh on.
        try addHost(app, label: "pqmac", port: "22", requirePQ: false)
        connect(app, "pqmac")
        let badge = app.buttons["pq-badge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.buttons["pq-classical-badge"].exists)
        attach(app, "pq-1-badge")
        badge.tap()
        let status = app.staticTexts["pq-info-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(status.label.contains("Post-quantum key exchange"), status.label)
        let algorithm = app.staticTexts["pq-info-algorithm"].firstMatch
        XCTAssertTrue(algorithm.exists, app.debugDescription)
        XCTAssertTrue(algorithm.label.contains("mlkem768x25519-sha256"), algorithm.label)
        attach(app, "pq-2-info-popover")
        dismissPopover(app)
        closeSessionAndMinimize(app)

        openAudit(app)
        let row = auditRow(app, "pqmac")
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(row.label.contains("Post-quantum"), row.label)
        XCTAssertTrue(row.label.contains("mlkem768x25519-sha256"), row.label)
        attach(app, "pq-3-host-audit")
    }

    /// (c): a server limited to curve25519-sha256. No Post-quantum badge; the
    /// quiet "Classical" one opens an explanation, and the audit says Classical.
    func testClassicalServerShowsNoBadge() throws {
        let app = XCUIApplication()
        app.launch()
        try addHost(app, label: "pqclassic", port: "2297", requirePQ: false)
        connect(app, "pqclassic")
        let classical = app.buttons["pq-classical-badge"]
        XCTAssertTrue(classical.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.buttons["pq-badge"].exists)
        attach(app, "pq-4-classical")
        classical.tap()
        let status = app.staticTexts["pq-info-status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(status.label.contains("Classical key exchange"), status.label)
        let algorithm = app.staticTexts["pq-info-algorithm"].firstMatch
        XCTAssertTrue(algorithm.label.contains("curve25519-sha256"), algorithm.label)
        let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'OpenSSH 9.9'")).firstMatch
        XCTAssertTrue(explanation.exists, app.debugDescription)
        attach(app, "pq-5-classical-info")
        dismissPopover(app)
        closeSessionAndMinimize(app)

        openAudit(app)
        let row = auditRow(app, "pqclassic")
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(row.label.contains("Classical"), row.label)
        XCTAssertFalse(row.label.contains("Post-quantum"), row.label)
    }

    /// (d): Require Post-quantum against the classical-only server fails with
    /// the clear message, and no session is ever shown as connected.
    func testRequirePostQuantumFailsAgainstClassicalServer() throws {
        let app = XCUIApplication()
        app.launch()
        try addHost(app, label: "pqstrict", port: "2297", requirePQ: true)
        connect(app, "pqstrict")
        XCTAssertTrue(app.staticTexts["Connection Failed"].waitForExistence(timeout: 30), app.debugDescription)
        let message = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS \"doesn't support post-quantum key exchange\"")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["pq-badge"].exists)
        XCTAssertFalse(app.buttons["pq-classical-badge"].exists)
        attach(app, "pq-6-require-failed")
    }

    /// Require Post-quantum against a server that can do it still connects,
    /// and the only key exchange offered is the ML-KEM hybrid.
    func testRequirePostQuantumConnectsToPostQuantumServer() throws {
        let app = XCUIApplication()
        app.launch()
        try addHost(app, label: "pqstrictmac", port: "22", requirePQ: true)
        connect(app, "pqstrictmac")
        XCTAssertTrue(app.buttons["pq-badge"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Connection Failed"].exists)
        attach(app, "pq-7-require-ok")
    }
}
#endif
