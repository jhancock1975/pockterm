import XCTest

/// Glasses mode and the key bar. Run on a glasses simulator
/// (scripts/make-glasses-simulator); the phone's keyboard window holds the bar.
final class GlassesKeyBarUITests: XCTestCase {
    /// `TEST_RUNNER_ORIENTATION=landscape` runs every test with the phone
    /// turned sideways (scripts/test-glasses does both).
    override func setUp() {
        continueAfterFailure = true
        let landscape = ProcessInfo.processInfo.environment["ORIENTATION"] == "landscape"
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func connect(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += extra
        app.launch()
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 10), app.debugDescription)
        hostRow.tap()
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 20)
                      || app.buttons["glasses-use-trackpad"].waitForExistence(timeout: 10),
                      "not in glasses mode: \(app.debugDescription)")
        sleep(3)
        return app
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Plain glasses mode (trackpad on the phone): the key bar sits above the
    /// soft keyboard.
    func testKeyBarInTrackpadMode() throws {
        let app = connect()
        shot("trackpad-mode")
        let keyboardUp = app.keyboards.firstMatch.exists
        let bar = app.buttons["Hide Keyboard"]
        print("TRACKPAD keyboard=\(keyboardUp) hideKey=\(bar.exists) esc=\(app.buttons["Esc"].exists)")
        XCTAssertTrue(keyboardUp, "no soft keyboard in glasses mode")
        XCTAssertTrue(bar.exists, "no key bar in glasses mode")
    }

    /// Mouse Mode: the phone is the mouse's surface, so it starts without a
    /// keyboard; Show Keyboard brings it up with the key bar, the key bar's
    /// Hide Keyboard (or the button) takes it down, and a click above the
    /// keyboard still reaches the glasses.
    func testKeyboardInMouseMode() throws {
        let app = connect(["-fakeMouseConnected", "YES", "-fakeMousePointer", "YES",
                           "-glassesBluetoothMouse", "YES"])
        XCTAssertTrue(app.buttons["glasses-use-trackpad"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "keyboard up before asking")
        let toggle = app.buttons["glasses-mouse-keyboard"]
        XCTAssertTrue(toggle.exists, "no keyboard button")
        shot("mouse-1-before")

        toggle.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "Show Keyboard showed no keyboard")
        let keyBarHide = app.keyboards.firstMatch.exists ? keyBarHideKey(app) : nil
        shot("mouse-2-keyboard")
        print("MOUSEKB labels=\(app.buttons.allElementsBoundByIndex.map(\.label))")
        XCTAssertNotNil(keyBarHide, "no key bar above the keyboard")
        // The buttons stay clear of the keyboard.
        XCTAssertLessThan(app.buttons["glasses-use-trackpad"].frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        // Typing still reaches the terminal through the proxy.
        app.typeText("echo MOUSE-KB > /tmp/pockterm-mouse-kb\n")
        sleep(2)
        let typed = (try? String(contentsOfFile: "/tmp/pockterm-mouse-kb", encoding: .utf8)) ?? ""
        XCTAssertTrue(typed.contains("MOUSE-KB"), "typing didn't arrive: \(typed)")

        // A click on the part of the phone the keyboard doesn't cover is still the glasses'.
        let window = app.windows.containing(.button, identifier: "glasses-use-trackpad").firstMatch
        let before = clicks(app)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        sleep(1)
        XCTAssertGreaterThan(clicks(app), before, "click above the keyboard didn't reach the glasses")

        keyBarHide?.tap()
        XCTAssertTrue(waitGone(app.keyboards.firstMatch), "Hide Keyboard on the key bar left the keyboard up")
        XCTAssertTrue(app.buttons["glasses-use-trackpad"].exists, "left Mouse Mode")
        shot("mouse-3-hidden")

        // And the button does the same.
        toggle.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        toggle.tap()
        XCTAssertTrue(waitGone(app.keyboards.firstMatch), "the button didn't hide the keyboard")
    }

    /// The Keyboard button on the glasses, clicked with the glasses pointer
    /// from the phone in Mouse Mode (-fakeMousePointer): it brings up the
    /// keyboard and key bar, and it doesn't leak a click into the terminal.
    func testGlassesKeyboardButtonInMouseMode() throws {
        try? FileManager.default.removeItem(atPath: "/tmp/pockterm-kbbtn")
        let app = connect(["-fakeMouseConnected", "YES", "-fakeMousePointer", "YES",
                           "-glassesBluetoothMouse", "YES"])
        let back = app.buttons["glasses-use-trackpad"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let window = app.windows.containing(.button, identifier: "glasses-use-trackpad").firstMatch
        // Where the glasses' bottom-right corner is on the phone (the safe area
        // and 16:9 against the phone's own shape move it).
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let corner = CGVector(dx: 0.94, dy: pad ? 0.965 : 0.915)
        window.coordinate(withNormalizedOffset: corner).tap()
        sleep(1)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10),
                      "clicking the glasses' Keyboard button showed no keyboard")
        XCTAssertNotNil(keyBarHideKey(app), "no key bar")
        shot("glasses-button-1-up")
        keyBarHideKey(app)?.tap()
        XCTAssertTrue(waitGone(app.keyboards.firstMatch))
        // And again.
        window.coordinate(withNormalizedOffset: corner).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "second click showed nothing")
        app.typeText("echo KB-BTN > /tmp/pockterm-kbbtn\n")
        sleep(2)
        XCTAssertTrue(((try? String(contentsOfFile: "/tmp/pockterm-kbbtn", encoding: .utf8)) ?? "").contains("KB-BTN"))
    }

    /// Plain glasses mode: the trackpad drives the pointer to the Keyboard
    /// button, and a tap clicks it. The keyboard is up on arrival, so the
    /// first click hides it and the second brings it back with the key bar.
    func testGlassesKeyboardButtonOnTrackpad() throws {
        let app = connect()
        let pad = app.descendants(matching: .any)["glasses-trackpad"]
        XCTAssertTrue(pad.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        func toCorner() {
            let a = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1))
            let b = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9))
            for _ in 0..<4 { a.press(forDuration: 0.1, thenDragTo: b, withVelocity: 800, thenHoldForDuration: 0.1) }
        }
        toCorner()
        pad.tap()
        XCTAssertTrue(waitGone(app.keyboards.firstMatch), "click on the Keyboard button left the keyboard up")
        shot("glasses-trackpad-1-hidden")
        toCorner()
        pad.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "second click showed nothing")
        XCTAssertNotNil(keyBarHideKey(app), "no key bar")
        shot("glasses-trackpad-2-shown")
    }

    /// The key bar's ctrl, meta and esc reach the remote shell with no hardware
    /// keyboard: `cat -v` shows the bytes it receives (^A, ^[x, ^[), and ctrl-D
    /// at the start of a line ends it.
    private func exerciseModifiers(_ app: XCUIApplication, tag: String) {
        let out = "/tmp/pockterm-ctrl-\(tag)", back = "/tmp/pockterm-ctrl-\(tag)-back"
        try? FileManager.default.removeItem(atPath: out)
        try? FileManager.default.removeItem(atPath: back)
        func key(_ label: String) -> XCUIElement {
            let k = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
            XCTAssertTrue(k.waitForExistence(timeout: 5), "no \(label) key on the key bar")
            return k
        }
        app.typeText("cat -v > \(out)\n")
        sleep(1)
        key("ctrl").tap()
        app.typeText("a")
        key("meta").tap()
        app.typeText("x")
        key("esc").tap()
        app.typeText("\n")
        key("ctrl").tap()
        app.typeText("d")
        sleep(1)
        app.typeText("echo BACK > \(back)\n")
        sleep(2)
        let got = (try? String(contentsOfFile: out, encoding: .utf8)) ?? ""
        print("CTRLTEST \(tag) cat -v saw: \(got.debugDescription)")
        XCTAssertTrue(got.contains("^A"), "ctrl+a didn't arrive: \(got.debugDescription)")
        XCTAssertTrue(got.contains("^[x"), "meta+x didn't arrive: \(got.debugDescription)")
        XCTAssertTrue(got.contains("^[\n") || got.hasSuffix("^["), "esc didn't arrive: \(got.debugDescription)")
        XCTAssertFalse(got.contains("echo BACK"), "ctrl+d didn't end cat: \(got.debugDescription)")
        XCTAssertTrue(((try? String(contentsOfFile: back, encoding: .utf8)) ?? "").contains("BACK"),
                      "shell didn't come back after ctrl+d")
    }

    /// Ctrl, Meta and Esc from the key bar in plain glasses mode.
    func testKeyBarModifiersInTrackpadMode() throws {
        let app = connect()
        XCTAssertTrue(app.keyboards.firstMatch.exists, "no soft keyboard in glasses mode")
        exerciseModifiers(app, tag: "trackpad")
    }

    /// The same in Mouse Mode, after Show Keyboard.
    func testKeyBarModifiersInMouseMode() throws {
        let app = connect(["-fakeMouseConnected", "YES", "-fakeMousePointer", "YES",
                           "-glassesBluetoothMouse", "YES"])
        let toggle = app.buttons["glasses-mouse-keyboard"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        exerciseModifiers(app, tag: "mouse")
    }

    private func keyBarHideKey(_ app: XCUIApplication) -> XCUIElement? {
        let keys = app.buttons.matching(NSPredicate(format: "label == %@", "Hide Keyboard"))
        for i in 0..<keys.count where keys.element(boundBy: i).identifier != "glasses-mouse-keyboard" {
            return keys.element(boundBy: i)
        }
        return nil
    }

    private func clicks(_ app: XCUIApplication) -> Int {
        let line = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'clicks'")).firstMatch.label
        guard let r = line.range(of: #"clicks (\d+)"#, options: .regularExpression) else { return -1 }
        return Int(line[r].dropFirst(7)) ?? -1
    }

    private func waitGone(_ e: XCUIElement) -> Bool {
        let p = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: e)
        return XCTWaiter().wait(for: [p], timeout: 5) == .completed
    }
}
