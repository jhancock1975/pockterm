#if !targetEnvironment(macCatalyst) // iPhone/iPad gestures and simulator hooks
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

    /// `resetPick: false` keeps the keyboard the user last switched to, from
    /// an earlier launch; every other test starts with none picked.
    private func connect(_ extra: [String] = [], resetPick: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += extra
        if resetPick { app.launchArguments += ["-resetGlassesKeyboardPreference", "YES"] }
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

    /// Mouse Mode with a hardware keyboard attached (`-fakeHardwareKeyboard
    /// YES`; with none, the keyboard is drawn on the glasses instead, below):
    /// the phone is the mouse's surface, so it starts without a keyboard; Show Keyboard brings it up with the key bar, the key bar's
    /// Hide Keyboard (or the button) takes it down, and a click above the
    /// keyboard still reaches the glasses.
    func testKeyboardInMouseMode() throws {
        let app = connect(["-fakeMouseConnected", "YES", "-fakeMousePointer", "YES",
                           "-glassesBluetoothMouse", "YES", "-fakeHardwareKeyboard", "YES"])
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
                           "-glassesBluetoothMouse", "YES", "-fakeHardwareKeyboard", "YES"])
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

    /// Plain glasses mode: the trackpad drives the pointer to the Screen
    /// Keyboard button (bottom left), and a tap clicks it. The keyboard is
    /// drawn on the glasses, and the phone's keyboard goes away (it's a switch).
    func testGlassesScreenKeyboardOnTrackpad() throws {
        let app = connect()
        let pad = app.descendants(matching: .any)["glasses-trackpad"]
        XCTAssertTrue(pad.waitForExistence(timeout: 10))
        let state = app.staticTexts["glasses-screen-kb-state"]
        XCTAssertTrue(state.waitForExistence(timeout: 10))
        XCTAssertEqual(state.label, "kb down")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the phone's keyboard isn't up on the trackpad")
        let a = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.1))
        let b = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.9))
        for _ in 0..<4 { a.press(forDuration: 0.1, thenDragTo: b, withVelocity: 800, thenHoldForDuration: 0.1) }
        pad.tap()
        let up = NSPredicate(format: "label == 'kb up'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: up, object: state)], timeout: 10),
                       .completed, "the Screen Keyboard button showed no keyboard on the glasses")
        XCTAssertTrue(waitGone(app.keyboards.firstMatch), "the phone's keyboard stayed up: the button switches to the glasses'")
        shot("screenkb-trackpad")
        // Tap again: the pointer is now over the glasses' keyboard, not the button.
        // Its Hide key is at the bottom right of it.
        for _ in 0..<4 {
            pad.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.9))
                .press(forDuration: 0.1, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)),
                       withVelocity: 800, thenHoldForDuration: 0.1)
        }
        pad.tap()
        let down = NSPredicate(format: "label == 'kb down'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: down, object: state)], timeout: 10),
                       .completed, "the Hide key, clicked with the trackpad, left the keyboard up")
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
                           "-glassesBluetoothMouse", "YES", "-fakeHardwareKeyboard", "YES"])
        let toggle = app.buttons["glasses-mouse-keyboard"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        exerciseModifiers(app, tag: "mouse")
    }

    // MARK: The keyboard drawn on the glasses

    /// Mouse Mode with no hardware keyboard (`-fakeHardwareKeyboard NO`).
    private func connectMouseNoKeyboard(resetPick: Bool = true) -> XCUIApplication {
        connect(["-fakeMouseConnected", "YES", "-fakeMousePointer", "YES",
                 "-glassesBluetoothMouse", "YES", "-fakeHardwareKeyboard", "NO"], resetPick: resetPick)
    }

    private func keyBarGlassesButton(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["keybar-glasses-keyboard"]
    }

    private func waitFor(_ e: XCUIElement, _ format: String, _ timeout: TimeInterval = 10) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: e)],
                         timeout: timeout) == .completed
    }

    private func glassesKeyboardIsUp(_ app: XCUIApplication) -> Bool {
        app.staticTexts["glasses-kb-state"].label == "kb up"
    }

    private func showGlassesKeyboard(_ app: XCUIApplication) {
        let toggle = app.buttons["glasses-mouse-keyboard"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        let up = NSPredicate(format: "label == 'kb up'")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(
            predicate: up, object: app.staticTexts["glasses-kb-state"])], timeout: 10), .completed,
                       "the glasses' keyboard didn't come up")
        sleep(1)
    }

    /// Where each of the glasses' keys is on the phone (the pointer position
    /// that reaches it): the app says, in development builds, since the test
    /// can't see the glasses. `char: [x, y, needsShift]` as fractions.
    private func keyMap(_ app: XCUIApplication) -> [String: [Double]] {
        let json = (app.staticTexts["glasses-kb-state"].value as? String) ?? ""
        let map = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: [Double]]
        XCTAssertNotNil(map, "no key map: \(json)")
        return map ?? [:]
    }

    /// Clicks glasses keys by name ("a", "ctrl", "return", "space"...), with the
    /// phone's pointer; a character that needs Shift clicks Shift first.
    private func click(_ app: XCUIApplication, _ keys: [String]) {
        let map = keyMap(app)
        let window = app.windows.containing(.button, identifier: "glasses-use-trackpad").firstMatch
        func tap(_ name: String) {
            guard let k = map[name] else { return XCTFail("no glasses key \(name)") }
            window.coordinate(withNormalizedOffset: CGVector(dx: k[0], dy: k[1])).tap()
        }
        for name in keys {
            if let k = map[name], k[2] == 1 { tap("shift") }
            tap(name)
        }
    }

    private func typeOnGlasses(_ app: XCUIApplication, _ text: String) {
        click(app, text.map { c in
            switch c {
            case " ": return "space"
            case "\n": return "return"
            default: return String(c)
            }
        })
    }

    private func contents(_ path: String) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    }

    /// Show Keyboard in Mouse Mode with no hardware keyboard puts the keyboard
    /// on the glasses and leaves the phone's alone (it would cover the part
    /// of the phone the mouse clicks on); its Hide key takes it away.
    func testGlassesScreenKeyboardReplacesPhoneKeyboard() throws {
        let app = connectMouseNoKeyboard()
        XCTAssertTrue(app.buttons["glasses-use-trackpad"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        showGlassesKeyboard(app)
        shot("screenkb-1-up")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the phone's keyboard came up")
        XCTAssertFalse(app.buttons["Hide Keyboard"].exists && keyBarHideKey(app) != nil, "the phone's key bar came up")
        XCTAssertTrue(glassesKeyboardIsUp(app))
        XCTAssertEqual(app.buttons["glasses-mouse-keyboard"].label, "Hide Keyboard")
        click(app, ["hide"])
        sleep(1)
        XCTAssertFalse(glassesKeyboardIsUp(app), "the Hide key left the keyboard up")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        shot("screenkb-2-hidden")
        // The button brings it back.
        showGlassesKeyboard(app)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the phone's keyboard came up the second time")
    }

    /// Typing with the glasses' keys, clicked with the pointer.
    func testGlassesScreenKeyboardTypes() throws {
        let file = "/tmp/pockterm-glasskb"
        try? FileManager.default.removeItem(atPath: file)
        let app = connectMouseNoKeyboard()
        showGlassesKeyboard(app)
        typeOnGlasses(app, "echo GLASSKB > \(file)\n")
        shot("screenkb-3-typed")
        sleep(2)
        XCTAssertTrue(contents(file).contains("GLASSKB"), "typing didn't arrive: \(contents(file).debugDescription)")
    }

    /// Ctrl and Meta latch for the next key, as on the key bar: `cat -v` shows
    /// the bytes (^A, ^[x), and Ctrl-D ends it.
    func testGlassesScreenKeyboardModifiers() throws {
        let out = "/tmp/pockterm-glasskb-ctrl", back = "/tmp/pockterm-glasskb-back"
        for f in [out, back] { try? FileManager.default.removeItem(atPath: f) }
        let app = connectMouseNoKeyboard()
        showGlassesKeyboard(app)
        typeOnGlasses(app, "cat -v > \(out)\n")
        sleep(1)
        click(app, ["ctrl", "a", "meta", "x", "esc", "return"])
        shot("screenkb-4-modifiers")
        click(app, ["ctrl", "d"])
        sleep(1)
        typeOnGlasses(app, "echo BACK > \(back)\n")
        sleep(2)
        let got = contents(out)
        print("GLASSKB-CTRL cat -v saw: \(got.debugDescription)")
        XCTAssertTrue(got.contains("^A"), "ctrl+a didn't arrive: \(got.debugDescription)")
        XCTAssertTrue(got.contains("^[x"), "meta+x didn't arrive: \(got.debugDescription)")
        XCTAssertTrue(got.contains("^[\n") || got.hasSuffix("^["), "esc didn't arrive: \(got.debugDescription)")
        XCTAssertTrue(contents(back).contains("BACK"), "the shell didn't come back after ctrl+d")
    }

    /// Touch typists can have the phone's keyboard: the glasses' Phone Keyboard
    /// key switches to it (iOS keyboard and key bar up, the glasses' gone), the
    /// key bar's Glasses button switches back, and typing works after each.
    func testSwitchBetweenGlassesAndPhoneKeyboards() throws {
        let one = "/tmp/pockterm-switch-1", two = "/tmp/pockterm-switch-2", three = "/tmp/pockterm-switch-3"
        for f in [one, two, three] { try? FileManager.default.removeItem(atPath: f) }
        let app = connectMouseNoKeyboard()
        showGlassesKeyboard(app)
        typeOnGlasses(app, "echo ONE > \(one)\n")

        click(app, ["phone"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "the Phone Keyboard key showed no keyboard")
        XCTAssertTrue(keyBarGlassesButton(app).waitForExistence(timeout: 5), "no Glasses button on the key bar")
        XCTAssertTrue(waitFor(app.staticTexts["glasses-kb-state"], "label == 'kb down'"), "the glasses' keyboard stayed up")
        XCTAssertNotNil(keyBarHideKey(app), "no key bar")
        shot("switch-1-phone")
        app.typeText("echo TWO > \(two)\n")

        keyBarGlassesButton(app).tap()
        XCTAssertTrue(waitFor(app.staticTexts["glasses-kb-state"], "label == 'kb up'"), "the Glasses button didn't bring the glasses' keyboard up")
        XCTAssertTrue(waitGone(app.keyboards.firstMatch), "the phone's keyboard stayed up")
        sleep(1)
        shot("switch-2-glasses")
        typeOnGlasses(app, "echo THREE > \(three)\n")
        sleep(2)
        XCTAssertTrue(contents(one).contains("ONE"), "typing on the glasses: \(contents(one))")
        XCTAssertTrue(contents(two).contains("TWO"), "typing on the phone: \(contents(two))")
        XCTAssertTrue(contents(three).contains("THREE"), "typing on the glasses after switching back: \(contents(three))")
    }

    /// The last choice is remembered across a relaunch: the Show Keyboard
    /// button then opens that keyboard.
    func testKeyboardChoiceIsRemembered() throws {
        var app = connectMouseNoKeyboard()
        showGlassesKeyboard(app)
        click(app, ["phone"])
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.terminate()

        app = connectMouseNoKeyboard(resetPick: false)
        let toggle = app.buttons["glasses-mouse-keyboard"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "relaunched: Show Keyboard didn't open the phone's, the last choice")
        XCTAssertEqual(app.staticTexts["glasses-kb-state"].label, "kb down")
        // And back to the glasses', also remembered.
        keyBarGlassesButton(app).tap()
        XCTAssertTrue(waitFor(app.staticTexts["glasses-kb-state"], "label == 'kb up'"))
        app.terminate()

        app = connectMouseNoKeyboard(resetPick: false)
        XCTAssertTrue(app.buttons["glasses-mouse-keyboard"].waitForExistence(timeout: 10))
        app.buttons["glasses-mouse-keyboard"].tap()
        XCTAssertTrue(waitFor(app.staticTexts["glasses-kb-state"], "label == 'kb up'"), "relaunched: Show Keyboard didn't open the glasses'")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the phone's keyboard came up too")
    }

    /// A click on a glasses key is the keyboard's alone: with mouse reporting
    /// on, a click in the terminal reaches the program (a press and a
    /// release, ESC [ M), and a click on a key reaches nothing but the key.
    func testGlassesScreenKeyboardClickStaysOffTheTerminal() throws {
        let out = "/tmp/pockterm-glasskb-click"
        try? FileManager.default.removeItem(atPath: out)
        let app = connectMouseNoKeyboard()
        showGlassesKeyboard(app)
        typeOnGlasses(app, "printf '\\033[?1000h'; cat -v > \(out)\n")
        sleep(2)
        let clicksBefore = clicks(app)
        click(app, ["a", "b"])
        sleep(1)
        XCTAssertEqual(clicks(app), clicksBefore + 2, "the key clicks weren't counted as clicks")
        let window = app.windows.containing(.button, identifier: "glasses-use-trackpad").firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        sleep(1)
        click(app, ["return", "ctrl", "d"])
        sleep(2)
        let got = contents(out)
        print("GLASSKB-CLICK cat -v saw: \(got.debugDescription)")
        XCTAssertTrue(got.contains("ab"), "the keys didn't type: \(got.debugDescription)")
        // One click in the terminal: a press and a release.
        XCTAssertEqual(got.components(separatedBy: "^[[M").count - 1, 2,
                       "key clicks leaked into the terminal as mouse events: \(got.debugDescription)")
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
#endif
