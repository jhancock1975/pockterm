#if !targetEnvironment(macCatalyst) // iPhone/iPad gestures and simulator hooks
import XCTest

/// Footage for the "how to SSH from your iPhone" lesson video, filmed by
/// film-lesson.py with `simctl recordVideo` running alongside. Two parts,
/// because the credentials' username has to be the Mac's real account for the
/// connection to work, and that name must never be on screen: part A types a
/// stand-in name, the film script swaps the stored one while the app is down,
/// and part B connects. Typing is paced like a person (about 10 characters a
/// second), and each finished step is held for a couple of seconds.
///
/// Beats print as BEAT|<name>|<seconds-since-start>|<unix-time>.
final class LessonUITests: XCTestCase {

    private var start = Date()
    private func beat(_ name: String) {
        let now = Date()
        print("BEAT|\(name)|\(String(format: "%.2f", now.timeIntervalSince(start)))"
              + "|\(String(format: "%.3f", now.timeIntervalSince1970))")
    }

    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let quiescence = NSSelectorFromString("_setUsesQuiescenceWaiting:")
        if app.responds(to: quiescence) { app.perform(quiescence, with: nil) }
        start = Date()
        app.launch()
        return app
    }

    /// About ten characters a second. A single typeText call costs a third of a
    /// second whatever its length, so it goes three characters at a time.
    private func slowType(_ app: XCUIApplication, _ text: String) {
        var rest = Substring(text)
        while !rest.isEmpty {
            let t = Date()
            app.typeText(String(rest.prefix(3)))
            rest = rest.dropFirst(3)
            let spent = Date().timeIntervalSince(t)
            if spent < 0.3 { Thread.sleep(forTimeInterval: 0.3 - spent) }
        }
    }

    private func hold(_ s: Double = 2) { Thread.sleep(forTimeInterval: s) }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testLessonA() throws {
        let app = launch()

        // L0: the Connections tab, idle, no hosts.
        let add = app.navigationBars.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20), app.debugDescription)
        hold(1)
        beat("L0")
        hold(3)

        // L2: a key. It comes first because a host needs credentials and
        // credentials need a key (or a password).
        beat("L2")
        for _ in 0..<3 {
            app.openTab("Keychain")
            hold(1.5)
            if app.navigationBars["Keychain"].exists || app.staticTexts["No Keys"].exists { break }
        }
        app.navigationBars.buttons.firstMatch.tap()
        let generate = app.buttons["Generate Ed25519 Key…"]
        XCTAssertTrue(generate.waitForExistence(timeout: 5), app.debugDescription)
        hold(1)
        generate.tap()
        let alert = app.alerts["Generate Ed25519 Key"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        hold(1)
        alert.textFields.firstMatch.tap()
        slowType(app, "lesson")
        hold(1)
        alert.buttons["Generate"].tap()
        let row = app.staticTexts["lesson"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        hold(2)
        row.tap()
        let pub = app.textViews["publicKeyText"]
        if !pub.waitForExistence(timeout: 4) { row.tap() }
        XCTAssertTrue(pub.waitForExistence(timeout: 8), app.debugDescription)
        hold(2.5)
        shot(app, "key-detail")
        app.buttons["Copy Public Key"].tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 3), app.debugDescription)
        hold(2)
        // The film script appends the pasteboard to authorized_keys.
        let flag = "/tmp/fort-pockterm/authorized.flag"
        let deadline = Date().addingTimeInterval(20)
        while !FileManager.default.fileExists(atPath: flag), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: flag), "key never authorized")
        print("BEAT|key-authorized|\(String(format: "%.2f", Date().timeIntervalSince(start)))|0")

        // L1: the host.
        app.navigationBars.buttons.firstMatch.tap()      // back to the key list
        hold(0.8)
        app.openTab("Connections")
        hold(1)
        beat("L1")
        app.navigationBars.buttons["Add"].tap()
        app.buttons["New Host"].tap()
        let label = app.textFields["Label"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), app.debugDescription)
        hold(1)
        label.tap()
        slowType(app, "fort-pockterm")
        hold(0.8)
        let addr = app.textFields["Address"]
        addr.tap()
        slowType(app, "localhost")
        hold(1)
        shot(app, "host-form")

        let newCreds = app.buttons["New Credentials"]
        if app.buttons["Dismiss Keyboard"].exists { app.buttons["Dismiss Keyboard"].tap() }
        for _ in 0..<6 where !(newCreds.exists && newCreds.isHittable) {
            let anchor = app.staticTexts["Connection"].firstMatch
            let from = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -400)))
        }
        hold(1)
        newCreds.tap()
        let idLabel = app.textFields["Label"]
        XCTAssertTrue(idLabel.waitForExistence(timeout: 5), app.debugDescription)
        hold(1)
        idLabel.tap()
        slowType(app, "private")
        let user = app.textFields["Username"]
        user.tap()
        // The stand-in; film-lesson.py swaps in the real account name.
        slowType(app, "private")
        hold(1)
        app.segmentedControls.buttons["Key"].tap()
        hold(1)
        let keyPicker = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'None' OR value CONTAINS 'None'")).firstMatch
        XCTAssertTrue(keyPicker.waitForExistence(timeout: 5), app.debugDescription)
        keyPicker.tap()
        hold(1)
        app.buttons["lesson"].tap()
        hold(1.5)
        shot(app, "credentials")
        app.navigationBars.buttons["Save"].tap()
        hold(1)
        let idPicker = app.buttons.matching(NSPredicate(format:
            "(label CONTAINS 'Credentials' OR label CONTAINS 'None') AND NOT label CONTAINS 'New' AND label != 'Credentials'")).firstMatch
        XCTAssertTrue(idPicker.waitForExistence(timeout: 5), app.debugDescription)
        idPicker.tap()
        hold(1)
        app.buttons["private"].firstMatch.tap()
        hold(1.5)
        app.navigationBars.buttons["Save"].tap()
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'fort-pockterm'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hold(2.5)
        shot(app, "host-saved")
        beat("A-end")
        app.terminate()
    }

    func testLessonB() throws {
        let app = launch()
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'fort-pockterm'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 20), app.debugDescription)
        hold(1)
        beat("L3")
        hold(1.5)
        hostRow.tap()

        let trust = app.alerts.firstMatch
        XCTAssertTrue(trust.waitForExistence(timeout: 15), app.debugDescription)
        hold(3)
        shot(app, "trust-prompt")
        trust.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()

        let theme = app.buttons["Terminal Theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 30), app.debugDescription)
        hold(2.5)
        shot(app, "connected")
        // Raise the keyboard by tapping the terminal.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        hold(1.5)

        beat("L4")
        slowType(app, "uname -a"); hold(0.6); app.typeText("\n"); hold(2.5)
        shot(app, "uname")
        slowType(app, "ls"); hold(0.6); app.typeText("\n"); hold(2.5)

        beat("L5")
        slowType(app, "echo pockterm is macho"); hold(0.6); app.typeText("\n"); hold(2.5)
        slowType(app, "uptime"); hold(0.6); app.typeText("\n"); hold(2.5)
        shot(app, "uptime")

        beat("L6")
        slowType(app, "tmux"); hold(0.6); app.typeText("\n"); hold(3)
        shot(app, "tmux")
        slowType(app, "top"); hold(0.6); app.typeText("\n"); hold(5)
        shot(app, "top")
        app.typeText("q"); hold(2.5)
        beat("end")
    }
}
#endif
