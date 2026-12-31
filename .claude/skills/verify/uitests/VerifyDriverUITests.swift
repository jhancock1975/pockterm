import XCTest
import UIKit

/// Scripted driver for manual-style verification of the assistant-sheet
/// keyboard fix. Run phases individually with -only-testing.
final class VerifyDriverUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Phase 1: generate an Ed25519 key in the app and print its public key
    /// so the host can add it to ~/.ssh/authorized_keys.
    func testPhase1GenerateKey() throws {
        let app = XCUIApplication()
        app.launch()

        app.openTab("Keychain")

        // If a "verify" key already exists (rerun), just print it.
        let existing = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'ssh-ed25519'")).firstMatch
        if !existing.waitForExistence(timeout: 2) {
            app.navigationBars.buttons.firstMatch.tap() // the + button
            // Since key import (1.7), + opens a menu: Generate… / Import….
            let generate = app.buttons["Generate Ed25519 Key…"]
            if generate.waitForExistence(timeout: 2) { generate.tap() }
            let alert = app.alerts["Generate Ed25519 Key"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
            alert.textFields.firstMatch.tap()
            alert.textFields.firstMatch.typeText("verify")
            alert.buttons["Generate"].tap()
        }

        let pub = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'ssh-ed25519'")).firstMatch
        XCTAssertTrue(pub.waitForExistence(timeout: 5), app.debugDescription)
        print("PUBKEY_BEGIN>>>\(pub.label)<<<PUBKEY_END")
    }

    /// Issue #22: a generated key must open, show its whole public key, and
    /// copy and share it from visible buttons. The host then checks the
    /// simulator pasteboard (`xcrun simctl pbpaste`) against the printed key.
    func testKeyDetailCopyAndShare() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Keychain")

        let label = "issue22-\(Int(Date().timeIntervalSince1970))"
        app.navigationBars.buttons.firstMatch.tap() // the + button
        let generate = app.buttons["Generate Ed25519 Key…"]
        if generate.waitForExistence(timeout: 2) { generate.tap() }
        let alert = app.alerts["Generate Ed25519 Key"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText(label)
        alert.buttons["Generate"].tap()

        let row = app.staticTexts[label]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, name: "k22-1-list")
        row.tap()

        let pub = app.textViews["publicKeyText"]
        XCTAssertTrue(pub.waitForExistence(timeout: 5), app.debugDescription)
        let shown = pub.value as? String ?? ""
        XCTAssertTrue(shown.hasPrefix("ssh-ed25519 "), shown)
        XCTAssertTrue(shown.hasSuffix("\(label)@pockterm"), shown)
        print("K22_PUBKEY>>>\(shown)<<<")
        attach(app, name: "k22-2-detail")

        app.buttons["Copy Public Key"].tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 3), app.debugDescription)
        attach(app, name: "k22-3-copied")

        app.buttons["Share Public Key"].tap()
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, name: "k22-4-share")
    }

    /// Phase 2: create identity + host for the Mac's sshd, connect, raise the
    /// terminal keyboard, open the assistant sheet, and check the input bar
    /// sits above the keyboard with focus.
    func testPhase2KeyboardFix() throws {
        let app = XCUIApplication()
        app.launch()

        app.openTab("Connections")

        // Only build the host once; reruns reuse it.
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) {
            try createHost(app)
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        // TOFU host-key prompt on first connect.
        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }

        // Wait for the session to be connected (spinner gone, no failure view).
        let failed = app.staticTexts["Connection Failed"]
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if failed.exists { XCTFail("connection failed: \(app.debugDescription)") }
            if !spinner.exists { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "1-connected")

        // Tap the terminal to raise its keyboard.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let kb = app.keyboards.firstMatch
        XCTAssertTrue(kb.waitForExistence(timeout: 5), "terminal keyboard never appeared")
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "2-terminal-keyboard-up")
        print("TERMINAL_KB_FRAME>>>\(kb.frame)<<<")

        // Open the assistant sheet while the keyboard is up — the bug path.
        app.buttons["AI Assistant"].tap()

        let promptField = app.textFields["Ask the assistant…"]
        XCTAssertTrue(promptField.waitForExistence(timeout: 5), app.debugDescription)
        // Auto-focus should re-raise the keyboard inside the sheet.
        XCTAssertTrue(kb.waitForExistence(timeout: 5), "assistant keyboard never appeared")
        Thread.sleep(forTimeInterval: 1.5)
        attach(app, name: "3-assistant-sheet")

        let fieldFrame = promptField.frame
        let kbFrame = kb.frame
        print("ASSISTANT_FIELD_FRAME>>>\(fieldFrame)<<<")
        print("ASSISTANT_KB_FRAME>>>\(kbFrame)<<<")
        let focused = (promptField.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
        print("ASSISTANT_FIELD_FOCUSED>>>\(focused)<<<")

        XCTAssertTrue(promptField.isHittable, "prompt field not hittable")
        XCTAssertLessThanOrEqual(fieldFrame.maxY, kbFrame.minY + 1,
            "input bar (maxY \(fieldFrame.maxY)) is covered by keyboard (minY \(kbFrame.minY))")
        XCTAssertTrue(focused, "prompt field did not auto-focus")

        // Type into it end-to-end to prove the field is live.
        promptField.typeText("hello")
        attach(app, name: "4-typed-into-prompt")
    }

    /// Probe: the assistant sheet's manual keyboard avoidance must also hold
    /// on the common paths — opening with no terminal keyboard up, and
    /// dismissing then reopening the sheet.
    func testPhase3AssistantWithoutTerminalKeyboard() throws {
        let app = XCUIApplication()
        app.launch()

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline && spinner.exists {
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)

        let kb = app.keyboards.firstMatch
        print("PHASE3_PRE_KEYBOARD>>>\(kb.exists)<<<")

        // Round 1: open with no terminal keyboard up.
        app.buttons["AI Assistant"].tap()
        let promptField = app.textFields["Ask the assistant…"]
        XCTAssertTrue(promptField.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(kb.waitForExistence(timeout: 5), "keyboard never appeared")
        Thread.sleep(forTimeInterval: 1.5)
        attach(app, name: "5-assistant-no-terminal-kb")
        print("PHASE3_R1_FIELD>>>\(promptField.frame)<<< KB>>>\(kb.frame)<<<")
        XCTAssertTrue(promptField.isHittable, "round 1: prompt field not hittable")

        // Round 2: dismiss and reopen.
        app.navigationBars.buttons["Done"].tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["AI Assistant"].tap()
        XCTAssertTrue(promptField.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(kb.waitForExistence(timeout: 5), "keyboard never appeared on reopen")
        Thread.sleep(forTimeInterval: 1.5)
        attach(app, name: "6-assistant-reopened")
        print("PHASE3_R2_FIELD>>>\(promptField.frame)<<< KB>>>\(kb.frame)<<<")
        XCTAssertTrue(promptField.isHittable, "round 2: prompt field not hittable")
    }

    /// Phase 4: the minimize button hides the terminal without disconnecting,
    /// and both re-entry paths (the bottom accessory pill, tapping the live
    /// host row) restore the same session rather than reconnecting.
    ///
    /// Note: `fullScreenCover` has no interactive swipe-down dismissal, so the
    /// chevron is the only way out — don't bother testing a drag gesture.
    /// Note: `app.tabBars` exists even while the cover is presented; use the
    /// "Minimize" button's existence to tell whether the terminal is on screen.
    func testPhase4MinimizeAndRestore() throws {
        let app = XCUIApplication()
        app.launch()

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline && spinner.exists { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 2)

        let minimize = app.buttons["Minimize"]
        let pill = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Resume session'")).firstMatch
        XCTAssertTrue(minimize.waitForExistence(timeout: 5), "terminal not up: \(app.debugDescription)")
        attach(app, name: "7-connected-before-minimize")

        // Minimize: terminal goes away, pill appears, session survives.
        minimize.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5),
                      "no minimized-session pill: \(app.debugDescription)")
        XCTAssertFalse(minimize.exists, "terminal still on screen after minimize")
        attach(app, name: "8-minimized-pill")

        // The live host is marked in the list.
        XCTAssertTrue(app.images["Session open"].waitForExistence(timeout: 5),
                      "no live-session indicator on host row: \(app.debugDescription)")

        // Re-entry path 1: the pill.
        pill.tap()
        XCTAssertTrue(minimize.waitForExistence(timeout: 5),
                      "pill did not restore terminal: \(app.debugDescription)")
        // Still connected: no reconnect spinner, no failure view.
        XCTAssertFalse(app.staticTexts["Connection Failed"].exists, "session died across minimize")
        XCTAssertFalse(app.staticTexts["Session Closed"].exists, "session closed across minimize")
        attach(app, name: "9-restored-from-pill")

        // Re-entry path 2: tapping the live host row.
        minimize.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()
        XCTAssertTrue(minimize.waitForExistence(timeout: 5),
                      "host row did not restore session: \(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["Connection Failed"].exists, "host row reconnected instead of resuming")
        attach(app, name: "10-restored-from-host-row")
    }

    /// Marketing capture: seeds a host, connects, runs a command for a live
    /// terminal hero shot, opens the assistant, and captures the key screens.
    /// Run AFTER testPhase1GenerateKey + authorizing the key on the Mac.
    /// Intended for the iPhone 17 Pro Max destination (6.9" = 1320x2868).
    func testCaptureMarketing() throws {
        let app = XCUIApplication()
        app.launch()

        // 1. Hosts list (seed the host if this is a clean install).
        app.openTab("Connections")
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) {
            try createHost(app)
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "sc1-hosts")

        // 2. Connect.
        hostRow.tap()
        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let failed = app.staticTexts["Connection Failed"]
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if failed.exists { XCTFail("connection failed: \(app.debugDescription)") }
            if !spinner.exists { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)

        // 3. Run a couple of commands for a live hero shot, then hide the
        //    keyboard so the terminal fills the frame.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                      "terminal keyboard never appeared")
        app.typeText("uname -srm\n")
        Thread.sleep(forTimeInterval: 1)
        app.typeText("ls -la\n")
        Thread.sleep(forTimeInterval: 1.5)
        // Dismiss the keyboard: the Minimize/keyboard toolbar varies, so tap
        // the terminal and use the key bar's hide-keyboard control if present,
        // else just capture with the keyboard up.
        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "sc2-terminal")

        // 4. Assistant sheet with a typed question.
        if app.buttons["AI Assistant"].exists {
            app.buttons["AI Assistant"].tap()
            let promptField = app.textFields["Ask the assistant…"]
            if promptField.waitForExistence(timeout: 5) {
                promptField.tap()
                promptField.typeText("Why is my disk almost full?")
                Thread.sleep(forTimeInterval: 1.5)
                attach(app, name: "sc3-assistant")
                if app.navigationBars.buttons["Done"].exists {
                    app.navigationBars.buttons["Done"].tap()
                }
            }
        }

        // 5. Minimize to reach the tabs, then capture Keychain.
        Thread.sleep(forTimeInterval: 1)
        if app.buttons["Minimize"].exists { app.buttons["Minimize"].tap() }
        Thread.sleep(forTimeInterval: 1)
        if app.tabBars.buttons["Keychain"].exists {
            app.openTab("Keychain")
            Thread.sleep(forTimeInterval: 1)
            attach(app, name: "sc4-keychain")
        }
        // 6. Settings → AI Assistant config.
        if app.tabBars.buttons["Settings"].exists {
            app.openTab("Settings")
            Thread.sleep(forTimeInterval: 0.5)
            if app.buttons["AI Assistant"].exists {
                app.buttons["AI Assistant"].tap()
                Thread.sleep(forTimeInterval: 1)
                attach(app, name: "sc5-ai-settings")
            }
        }
    }

    /// App Store 1.1 capture: connects, shows a colorful live terminal, then
    /// captures the four feature screens the listing highlights — live theme
    /// picker, themed terminals (gallery), pinch-zoom + reset pill, and the
    /// keep-alive setting. Run AFTER testPhase1GenerateKey + authorizing the key.
    /// Intended for the iPhone 17 Pro Max destination (6.9" = 1320x2868).
    func testCaptureAppStore() throws {
        let app = XCUIApplication()
        app.launch()

        // Connect (seed the host on a clean install).
        app.openTab("Connections")
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) { try createHost(app) }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()
        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let failed = app.staticTexts["Connection Failed"]
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if failed.exists { XCTFail("connection failed: \(app.debugDescription)") }
            if !spinner.exists { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)

        // Colorful content so themes are visible. printf guarantees ANSI color
        // regardless of the remote shell's ls settings.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                      "terminal keyboard never appeared")
        // Move into a neutral demo repo and set a generic prompt so no personal
        // home-directory contents or hostname appear in the marketing shots.
        app.typeText("cd /tmp/pockterm-demo\n")
        Thread.sleep(forTimeInterval: 0.5)
        app.typeText("export PS1='aurora $ '\n")
        Thread.sleep(forTimeInterval: 0.4)
        app.typeText("clear\n")
        Thread.sleep(forTimeInterval: 0.5)
        app.typeText("ls -la\n")
        Thread.sleep(forTimeInterval: 0.8)
        app.typeText("git -c color.status=always status -sb\n")
        Thread.sleep(forTimeInterval: 0.8)
        app.typeText("git log --oneline --decorate -3\n")
        Thread.sleep(forTimeInterval: 1.0)
        hideKeyboard(app)
        attach(app, name: "as1-terminal-default")

        // 1. Live theme switch: open the picker, apply a visible theme so the
        //    terminal behind re-themes and the checkmark moves. (Solarized
        //    Dark/Light sit fully inside the medium detent — no scrolling.)
        let palette = app.buttons["Terminal Theme"]
        XCTAssertTrue(palette.waitForExistence(timeout: 5),
                      "palette button missing: \(app.debugDescription)")
        palette.tap()
        Thread.sleep(forTimeInterval: 1.2)
        tapThemeRow(app, "Solarized Dark")
        attach(app, name: "as2-theme-picker-live")

        // 2. Theme gallery: apply a light theme, dismiss the sheet, and capture
        //    the bare re-themed terminal with the keyboard down.
        tapThemeRow(app, "Solarized Light")
        dismissSheet(app)
        hideKeyboard(app)
        attach(app, name: "as3-theme-light-terminal")

        // 3. Pinch-zoom + reset pill (keyboard down for a clean frame).
        app.windows.firstMatch.pinch(withScale: 2.4, velocity: 1.4)
        Thread.sleep(forTimeInterval: 0.6)
        hideKeyboard(app)
        let resetPill = app.buttons["Reset zoom to default size"]
        XCTAssertTrue(resetPill.waitForExistence(timeout: 3),
                      "reset pill did not appear after pinch: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 0.4)
        attach(app, name: "as4-zoom-reset-pill")
        // Best-effort: the transient "Default size" HUD after tapping reset.
        resetPill.tap()
        Thread.sleep(forTimeInterval: 0.3)
        attach(app, name: "as5-zoom-default-hud")

        // 4. Keep-alive setting: minimize → Settings → Connection.
        Thread.sleep(forTimeInterval: 0.8)
        if app.buttons["Minimize"].exists { app.buttons["Minimize"].tap() }
        Thread.sleep(forTimeInterval: 1)
        if app.tabBars.buttons["Settings"].exists {
            app.openTab("Settings")
            Thread.sleep(forTimeInterval: 0.6)
            let connection = app.buttons.matching(
                NSPredicate(format: "label CONTAINS 'Connection'")).firstMatch
            if connection.waitForExistence(timeout: 5) {
                connection.tap()
                Thread.sleep(forTimeInterval: 1)
                attach(app, name: "as6-keepalive-setting")
            }
        }
    }

    /// Taps a theme row in the open picker. Each row's accessibility label is
    /// the theme name concatenated with its preview text ("Nord, user@host…"),
    /// so match by CONTAINS rather than an exact label.
    private func tapThemeRow(_ app: XCUIApplication, _ name: String) {
        let row = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
        if row.waitForExistence(timeout: 3) { row.tap() }
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// Dismisses the terminal's software keyboard via the key bar's hide-keyboard
    /// key. That key carries only the SF Symbol `keyboard.chevron.compact.down`
    /// (no text label) and is the last key in the horizontally scrollable bar,
    /// so swipe the bar left first, then try several label forms.
    private func hideKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.62))
            .press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.62)))
        Thread.sleep(forTimeInterval: 0.4)
        // The button's accessibility label is exactly "hide keyboard" (lowercase).
        // Do NOT use a CONTAINS 'keyboard' match — it also hits the system
        // "Next keyboard" switcher and flips the input language.
        let hk = app.buttons["hide keyboard"]
        if hk.waitForExistence(timeout: 2) {
            hk.tap()
            Thread.sleep(forTimeInterval: 0.7)
        }
    }

    /// Dismisses a medium-detent sheet with a downward drag from its grabber so
    /// the drag stays on the sheet and never taps the terminal behind it.
    private func dismissSheet(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.37))
            .press(forDuration: 0.05,
                   thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        Thread.sleep(forTimeInterval: 1)
    }

    /// Measures typematic backspace: how many DEL bytes reach the terminal
    /// when the software keyboard's delete key and the key bar's Backspace
    /// are each held down. Read the counts back out of the app's log:
    ///   xcrun simctl spawn booted log show --last 10m \
    ///     --predicate 'eventMessage CONTAINS "POCKVERIFY"'
    /// Markers: 'Q' (0x51) before the software-keyboard hold, 'W' (0x57)
    /// before the key bar hold, 'E' (0x45) after.
    func testBackspaceRepeat() throws {
        let app = XCUIApplication()
        app.launch()

        app.openTab("Connections")
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) {
            try createHost(app)
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline && spinner.exists {
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)

        // Raise the terminal keyboard.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        let kb = app.keyboards.firstMatch
        XCTAssertTrue(kb.waitForExistence(timeout: 10), "terminal keyboard never appeared")
        Thread.sleep(forTimeInterval: 1.5)
        attach(app, name: "kb-up")

        print("KEYS>>>\(app.keyboards.keys.allElementsBoundByIndex.map(\.identifier))<<<")

        // Element queries are resolved once, for their frames; the holds go
        // through raw coordinates. Re-resolving at press time loses the key
        // ("No matches found for Descendants matching type Key") as the
        // keyboard redraws. XCUITest also delivers each press only after the
        // app goes idle — about 60 s later here, since the terminal caret
        // animates forever — so the printed timestamps do not line up with the
        // log. Read the bursts off the log in order instead.
        var del = app.keys["delete"]
        if !del.waitForExistence(timeout: 5) { del = app.buttons["delete"] }
        XCTAssertTrue(del.waitForExistence(timeout: 5), "no delete key: \(app.keyboards.debugDescription)")
        let delPoint = point(app, in: del.frame)

        // Burst 1 — software keyboard delete with nothing typed locally. This
        // is the ordinary case: whatever is on the command line came from the
        // shell, so SwiftTerm's text-input buffer is empty. Without the
        // hasText override iOS refuses to repeat at all.
        print("HOLD_1_EMPTY_BUFFER_SOFT_DELETE>>>\(Date().timeIntervalSince1970)<<<")
        delPoint.press(forDuration: 3.0)
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "1-after-empty-buffer-hold")

        // Burst 2 — same key, after typing ten characters. Even unfixed this
        // one repeats, but only ten times, and then stops mid-hold.
        app.typeText("abcdefghij")
        Thread.sleep(forTimeInterval: 1)
        print("HOLD_2_TYPED_TEXT_SOFT_DELETE>>>\(Date().timeIntervalSince1970)<<<")
        delPoint.press(forDuration: 3.0)
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "2-after-typed-text-hold")

        // Burst 3 — the key bar's own Backspace, whose repeat is ours.
        let barBackspace = app.buttons["Backspace"]
        if barBackspace.waitForExistence(timeout: 5) {
            print("HOLD_3_KEYBAR>>>\(Date().timeIntervalSince1970)<<< frame=\(barBackspace.frame) hittable=\(barBackspace.isHittable)")
            point(app, in: barBackspace.frame).press(forDuration: 3.0)
        } else {
            print("KEYBAR_BACKSPACE_MISSING>>>true<<<")
        }
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "3-after-keybar-hold")
    }

    /// Discovery for the "key bar covers the bottom lines" backlog item.
    /// Connects, raises the terminal keyboard, and dumps the element tree plus
    /// the frames that matter, so the occlusion can be measured rather than
    /// argued from the constraint in TerminalHostView.
    func testKeyBarOcclusionGeometry() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) {
            try createHost(app)
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }

        let failed = app.staticTexts["Connection Failed"]
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if failed.exists { XCTFail("connection failed: \(app.debugDescription)") }
            if !spinner.exists { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                      "terminal keyboard never appeared")
        Thread.sleep(forTimeInterval: 1.5)

        print("GEOM>>> window=\(app.windows.firstMatch.frame)")
        print("GEOM>>> keyboard=\(app.keyboards.firstMatch.frame)")
        for name in ["esc", "ctrl", "tab"] {
            let b = app.buttons[name]
            if b.exists { print("GEOM>>> keybar button \(name)=\(b.frame)") }
        }
        // Fill the screen with numbered lines. Frame arithmetic through XCUI is
        // unreliable here (it reports the keyboard at minY 891 in an 874pt
        // window), so measure what a user actually sees: print more lines than
        // fit, and read which number ends up last.
        app.typeText("for i in $(seq 1 60); do echo \"LINE-$i\"; done\n")
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "occlusion-filled-hardware-kb")

        // Now raise the software keyboard explicitly via the key bar's own
        // keyboard button, which is the state the bug report describes.
        let kbButton = app.buttons["Show Keyboard"]
        if kbButton.exists {
            kbButton.tap()
            Thread.sleep(forTimeInterval: 2)
            attach(app, name: "occlusion-filled-software-kb")
            print("GEOM>>> after show keyboard, keyboard=\(app.keyboards.firstMatch.frame)")
            for name in ["esc", "ctrl"] where app.buttons[name].exists {
                print("GEOM>>> keybar \(name)=\(app.buttons[name].frame)")
            }
        } else {
            print("GEOM>>> no 'Show Keyboard' button; buttons present:")
            for b in app.buttons.allElementsBoundByIndex.prefix(20) {
                print("GEOM>>>   \(b.label) \(b.frame)")
            }
        }

        // Note: there is no "keyboard down, key bar still visible" state to
        // test on a touch-only device. Dismissing the keyboard resigns the
        // terminal's first responder status and the key bar goes with it —
        // it is an inputAccessoryView. The docked bar seen at launch here is
        // the simulator's hardware keyboard, i.e. an external keyboard on
        // device. Tapping Hide Keyboard then typing fails with "Neither
        // element nor any descendant has keyboard focus", which is that same
        // fact showing up as a test error.
    }

    /// Screenshots the SFTP browser so the modification-date column can be
    /// read in the real app. SFTP v3 carries no creation time, so this is
    /// mtime — the same thing `ls -l` shows.
    func testFileBrowserShowsDates() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) { try createHost(app) }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, spinner.exists { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 2)

        let browse = app.buttons["Browse Files"]
        XCTAssertTrue(browse.waitForExistence(timeout: 10), "no Browse Files button")
        browse.tap()
        Thread.sleep(forTimeInterval: 6)
        attach(app, name: "files-with-dates")

        // Directories show permissions + date. Navigate somewhere with real
        // files so the widest case — permissions, size AND timestamp on one
        // line — is the thing actually looked at. `renders` holds hundred-MB
        // videos, which is the longest size string anything here produces.
        for dir in ["git", "adult", "renders"] {
            let row = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@", dir)).firstMatch
            // The listing starts on dotfiles, so most targets are below the
            // fold; XCUI will not tap what it cannot see.
            var swipes = 0
            while !(row.exists && row.isHittable) && swipes < 12 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(row.exists && row.isHittable,
                          "never brought \(dir) into view after \(swipes) swipes")
            row.tap()
            Thread.sleep(forTimeInterval: 5)
        }
        attach(app, name: "files-with-sizes-and-dates")
        for t in app.staticTexts.allElementsBoundByIndex.prefix(40) where t.label.contains("MB") || t.label.contains("KB") || t.label.contains("bytes") {
            print("SIZEROW>>> \(t.label)")
        }

        // Dump a few subtitles so the date is checkable as text, not only
        // by eye in the screenshot.
        for t in app.staticTexts.allElementsBoundByIndex.prefix(30) where t.label.contains("-") {
            print("FILEROW>>> \(t.label)")
        }
    }

    /// Drives the sort menu in the SFTP browser: name order, then date
    /// (newest first), then date reversed. Prints the visible subtitles at
    /// each step so the order is checkable as text, and screenshots the open
    /// menu so the toolbar crowding can be judged by eye.
    func testFileBrowserSortsByDate() throws {
        let app = XCUIApplication()
        app.launch()
        try openRendersDirectory(app)

        attach(app, name: "sort-1-by-name")
        dumpRows(app, stage: "NAME-ASC")

        // The sort control is the only arrow.up.arrow.down button in the bar.
        let sortButton = app.navigationBars.buttons["Sort"]
        XCTAssertTrue(sortButton.waitForExistence(timeout: 5),
                      "no Sort button in the toolbar: " + app.navigationBars.debugDescription)
        sortButton.tap()
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "sort-2-menu-open")

        let dateItem = app.buttons["Date"]
        XCTAssertTrue(dateItem.waitForExistence(timeout: 5), app.debugDescription)
        dateItem.tap()
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "sort-3-by-date-newest")
        dumpRows(app, stage: "DATE-DESC")

        // Choosing the active field again must flip to oldest-first.
        sortButton.tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Date"].tap()
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "sort-4-by-date-oldest")
        dumpRows(app, stage: "DATE-ASC")
    }

    /// Connects and walks down to the directory with real files in it — the
    /// shared opening move for the two file-browser phases.
    private func openRendersDirectory(_ app: XCUIApplication) throws {
        app.openTab("Connections")

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) { try createHost(app) }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, spinner.exists { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 2)

        let browse = app.buttons["Browse Files"]
        XCTAssertTrue(browse.waitForExistence(timeout: 10), "no Browse Files button")
        browse.tap()
        Thread.sleep(forTimeInterval: 6)

        for dir in ["git", "adult", "renders"] {
            let row = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@", dir)).firstMatch
            var swipes = 0
            while !(row.exists && row.isHittable) && swipes < 12 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(row.exists && row.isHittable,
                          "never brought \(dir) into view after \(swipes) swipes")
            row.tap()
            Thread.sleep(forTimeInterval: 5)
        }
    }

    /// Prints each visible row as "name | subtitle" so the order can be
    /// compared against `ls` on the Mac without reading a screenshot.
    private func dumpRows(_ app: XCUIApplication, stage: String) {
        for row in app.buttons.allElementsBoundByIndex.prefix(40) {
            let label = row.label
            guard label.contains("rw") || label.contains("rwx") else { continue }
            print("SORTROW[\(stage)]>>> \(label.replacingOccurrences(of: "\n", with: " | "))")
        }
    }

    /// Proves the caret stops blinking once the shell exits.
    ///
    /// A screenshot cannot show the absence of an animation, so this samples
    /// the terminal repeatedly and counts how many distinct frames come back.
    /// A blinking caret fades over 0.7s and autoreverses, so samples spread
    /// across a couple of seconds must differ; a steady one must not. The
    /// live session is measured first as a positive control — without it a
    /// caret that had simply stopped being drawn would pass.
    func testCaretStopsBlinkingWhenTheSessionDies() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)

        let terminal = app.textViews.firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10), app.debugDescription)
        // The caret only animates while the terminal holds keyboard focus,
        // which is also the state someone is in when their session dies.
        terminal.tap()
        Thread.sleep(forTimeInterval: 2)

        let live = distinctFrames(of: terminal, samples: 8, gap: 0.25)
        print("CARET>>> live session: \(live) distinct frames")
        XCTAssertGreaterThan(live, 1,
                             "control failed: the caret was not blinking even while connected, "
                             + "so this phase cannot prove anything about the dead case")

        terminal.typeText("exit\n")
        let closed = app.staticTexts["Session Closed"]
        XCTAssertTrue(closed.waitForExistence(timeout: 20),
                      "shell never reported closed: " + app.debugDescription)
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "caret-after-session-died")

        let dead = distinctFrames(of: terminal, samples: 8, gap: 0.25)
        print("CARET>>> dead session: \(dead) distinct frames")
        XCTAssertEqual(dead, 1, "the caret is still animating after the shell exited")
    }

    /// Auto-reconnect into tmux, end to end. Needs the `mac` host pointed at
    /// the throwaway sshd (`scripts/reconnect-test-sshd start`, port 2223) with
    /// tmux attach on, and a watcher on the Mac that kills that sshd's session
    /// processes once `/tmp/pockterm-rc-pid1` appears. The shell's pid is
    /// written before the drop and after the reconnect: the same pid means the
    /// app came back into the same tmux shell, not a fresh one.
    func testAutoReconnectIntoTmux() throws {
        for f in ["pid1", "pid2", "tmux2"] { try? FileManager.default.removeItem(atPath: "/tmp/pockterm-rc-\(f)") }
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        let terminal = app.textViews.firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10), app.debugDescription)
        Thread.sleep(forTimeInterval: 4)   // the tmux command lands after the shell opens
        terminal.tap()
        terminal.typeText("echo $$ > /tmp/pockterm-rc-pid1\n")
        attach(app, name: "rc-1-before-drop")
        print("RC>>> waiting for the drop")

        let reconnecting = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Reconnecting…")).firstMatch
        if reconnecting.waitForExistence(timeout: 60) {
            attach(app, name: "rc-2-reconnecting")
            print("RC>>> saw Reconnecting…")
        }
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, reconnecting.exists { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertFalse(app.staticTexts["Connection Lost"].exists, app.debugDescription)
        Thread.sleep(forTimeInterval: 4)
        terminal.tap()
        terminal.typeText("echo $$ > /tmp/pockterm-rc-pid2; echo \"$TMUX\" > /tmp/pockterm-rc-tmux2\n")
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "rc-3-after-reconnect")
        let pid1 = (try? String(contentsOfFile: "/tmp/pockterm-rc-pid1", encoding: .utf8)) ?? "nil"
        let pid2 = (try? String(contentsOfFile: "/tmp/pockterm-rc-pid2", encoding: .utf8)) ?? "nil"
        print("RC>>> pid1=\(pid1.trimmingCharacters(in: .whitespacesAndNewlines)) pid2=\(pid2.trimmingCharacters(in: .whitespacesAndNewlines))")
        XCTAssertNotEqual(pid2, "nil", "no command ran after the reconnect")
        XCTAssertEqual(pid1, pid2, "came back to a different shell, not the same tmux session")
    }

    /// The follow-me reattach: Reopen in tmux OFF for the host, the user
    /// starts tmux by hand under their own name, the connection drops, and
    /// the app must come back into that session. Same setup as
    /// testAutoReconnectIntoTmux but with `ZTMUXATTACH=0`; the drop watcher
    /// must wait for `/tmp/pockterm-rc-pid1` plus ~15 s so the app's tracker
    /// (every 10 s) has seen the session.
    func testReconnectFollowsTmuxStartedByHand() throws {
        try followTmuxStartedByHand(server: nil)
    }

    /// The same, with tmux on a server of its own (`tmux -L handsock`). The
    /// tracker used to ask only the default server, so this came back to a
    /// plain shell. After the reconnect the shell must be in `handmade` on
    /// the `handsock` socket.
    func testReconnectFollowsTmuxOnItsOwnServer() throws {
        try followTmuxStartedByHand(server: "handsock")
    }

    private func followTmuxStartedByHand(server: String?) throws {
        for f in ["pid1", "pid2", "tmux2"] { try? FileManager.default.removeItem(atPath: "/tmp/pockterm-rc-\(f)") }
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        let terminal = app.textViews.firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10), app.debugDescription)
        Thread.sleep(forTimeInterval: 3)
        terminal.tap()
        terminal.typeText("tmux\(server.map { " -L \($0)" } ?? "") new -A -s handmade\n")
        Thread.sleep(forTimeInterval: 3)
        terminal.typeText("echo $$ > /tmp/pockterm-rc-pid1\n")
        attach(app, name: "hand-1-before-drop")
        print("RC>>> waiting for the drop")

        let reconnecting = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Reconnecting…")).firstMatch
        if reconnecting.waitForExistence(timeout: 90) {
            attach(app, name: "hand-2-reconnecting")
            print("RC>>> saw Reconnecting…")
        }
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, reconnecting.exists { Thread.sleep(forTimeInterval: 0.5) }
        XCTAssertFalse(app.staticTexts["Connection Lost"].exists, app.debugDescription)
        Thread.sleep(forTimeInterval: 4)
        terminal.tap()
        terminal.typeText("echo $$ > /tmp/pockterm-rc-pid2; tmux display -p '#S #{socket_path}' > /tmp/pockterm-rc-tmux2\n")
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "hand-3-after-reconnect")
        let read = { (f: String) in ((try? String(contentsOfFile: "/tmp/pockterm-rc-\(f)", encoding: .utf8)) ?? "nil").trimmingCharacters(in: .whitespacesAndNewlines) }
        print("RC>>> pid1=\(read("pid1")) pid2=\(read("pid2")) session=\(read("tmux2"))")
        XCTAssertNotEqual(read("pid2"), "nil", "no command ran after the reconnect")
        XCTAssertEqual(read("pid1"), read("pid2"), "came back to a different shell, not the tmux session")
        XCTAssertTrue(read("tmux2").hasPrefix("handmade /"), read("tmux2"))
        XCTAssertTrue(read("tmux2").hasSuffix("/" + (server ?? "default")), read("tmux2"))
    }

    /// The tmux session the shell was in is gone by the time the app
    /// reconnects (a server reboot): no attach to a dead name, and the host's
    /// startup snippet runs again. Host snippet must be
    /// `echo x >> /tmp/pockterm-rc-snip`; the Mac kills `handmade` on the test
    /// server, then drops the connection, once pid1 appears plus ~18 s.
    func testReconnectRunsSnippetWhenTmuxSessionIsGone() throws {
        for f in ["pid1", "pid2", "tmux2", "snip"] { try? FileManager.default.removeItem(atPath: "/tmp/pockterm-rc-\(f)") }
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        let terminal = app.textViews.firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10), app.debugDescription)
        Thread.sleep(forTimeInterval: 3)
        terminal.tap()
        terminal.typeText("tmux new -A -s handmade\n")
        Thread.sleep(forTimeInterval: 3)
        terminal.typeText("echo $$ > /tmp/pockterm-rc-pid1\n")
        let reconnecting = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Reconnecting…")).firstMatch
        _ = reconnecting.waitForExistence(timeout: 90)
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, reconnecting.exists { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 4)
        terminal.tap()
        terminal.typeText("echo $$ > /tmp/pockterm-rc-pid2; echo \"${TMUX:-none}\" > /tmp/pockterm-rc-tmux2\n")
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "gone-after-reconnect")
        let read = { (f: String) in ((try? String(contentsOfFile: "/tmp/pockterm-rc-\(f)", encoding: .utf8)) ?? "nil").trimmingCharacters(in: .whitespacesAndNewlines) }
        let snips = read("snip").split(separator: "\n").count
        print("RC>>> pid1=\(read("pid1")) pid2=\(read("pid2")) tmux=\(read("tmux2")) snippetRuns=\(snips)")
        XCTAssertNotEqual(read("pid2"), "nil", "no command ran after the reconnect")
        XCTAssertEqual(read("tmux2"), "none", "should be a plain shell, the session is gone")
        XCTAssertEqual(snips, 2, "startup snippet should run on connect and again after the reconnect")
    }

    /// Samples an element's rendering and returns how many of the frames
    /// differ. Anything still animating shows up as more than one.
    private func distinctFrames(of element: XCUIElement, samples: Int, gap: TimeInterval) -> Int {
        var seen = Set<Data>()
        for _ in 0..<samples {
            seen.insert(element.screenshot().pngRepresentation)
            Thread.sleep(forTimeInterval: gap)
        }
        return seen.count
    }

    /// Connects to the Mac's sshd and waits for the shell, without opening the
    /// file browser.
    private func connectToMac(_ app: XCUIApplication) throws {
        app.openTab("Connections")
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) { try createHost(app) }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, spinner.exists { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 3)
    }

    /// Runs emacs inside tmux over the real SSH session and screenshots the
    /// screen after each redraw-heavy action. The keystrokes are sent from the
    /// Mac with `tmux send-keys` (see `tmux-drive.sh` beside this file) rather than
    /// through XCUITest, because C-x C-s does not survive `typeText`.
    ///
    /// What to look for: the emacs menu bar must stay on the top row, the mode
    /// line must stay directly above tmux's status line, and no row may be
    /// duplicated or shifted. Compare against `tmux -L v capture-pane -p -t v`
    /// run on the Mac.
    func testTmuxEmacsModeLine() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) {
            try createHost(app)
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }

        let failed = app.staticTexts["Connection Failed"]
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if failed.exists { XCTFail("connection failed: \(app.debugDescription)") }
            if !spinner.exists { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                      "terminal keyboard never appeared")
        Thread.sleep(forTimeInterval: 1.5)

        app.typeText("$HOME/git/pockterm/.claude/skills/verify/tmux-drive.sh\n")

        Thread.sleep(forTimeInterval: 8)
        attach(app, name: "tmux-00-startup")
        Thread.sleep(forTimeInterval: 8)
        attach(app, name: "tmux-01-after-first-save")
        Thread.sleep(forTimeInterval: 9)
        attach(app, name: "tmux-02-after-paging")
        Thread.sleep(forTimeInterval: 8)
        attach(app, name: "tmux-03-after-repeated-saves")
    }

    /// The occlusion report as filed: **at initial login**, before anything
    /// forces a re-layout, with whatever key bar the user has saved.
    ///
    /// Measures the terminal's own element frame against the key bar buttons'.
    /// Those are real view frames — it is only `app.keyboards.frame` that lies
    /// on iOS 26 (it omits the predictive bar), so do not use that here.
    /// If the terminal's maxY is below a key bar button's minY, the terminal
    /// is drawn underneath the bar and the bottom rows are occluded.
    func testKeyBarOcclusionAtInitialLogin() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        if !hostRow.waitForExistence(timeout: 2) {
            try createHost(app)
        }
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        hostRow.tap()

        let hostKeyAlert = app.alerts["Verify Host Key"]
        if hostKeyAlert.waitForExistence(timeout: 8) {
            hostKeyAlert.buttons.matching(
                NSPredicate(format: "label BEGINSWITH 'Accept'")).firstMatch.tap()
        }
        let failed = app.staticTexts["Connection Failed"]
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if failed.exists { XCTFail("connection failed: \(app.debugDescription)") }
            if !spinner.exists { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "login-0-connected-no-keyboard")
        report(app, "before keyboard")

        // Raise the keyboard and measure immediately — no typing, nothing that
        // would force the layout to settle a second time.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                      "terminal keyboard never appeared")
        Thread.sleep(forTimeInterval: 1.0)
        attach(app, name: "login-1-keyboard-just-up")
        report(app, "keyboard just up")

        // Give it longer in case this is a settling problem rather than a
        // constant offset.
        Thread.sleep(forTimeInterval: 3.0)
        attach(app, name: "login-2-keyboard-settled")
        report(app, "keyboard settled")

        // Now fill the screen, which is what the earlier probe did first.
        app.typeText("for i in $(seq 1 60); do echo \"LINE-$i\"; done\n")
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "login-3-after-output")
        report(app, "after output")
    }

    /// Prints the terminal's frame against the key bar's, in window space.
    private func report(_ app: XCUIApplication, _ stage: String) {
        let window = app.windows.firstMatch.frame
        let terminal = app.textViews.firstMatch
        print("OCCL>>> [\(stage)] window=\(window)")
        guard terminal.exists else { print("OCCL>>> [\(stage)] no terminal element"); return }
        let t = terminal.frame
        print("OCCL>>> [\(stage)] terminal=\(t) maxY=\(t.maxY)")
        var barTop: CGFloat = .greatestFiniteMagnitude
        for name in ["esc", "ctrl", "meta", "tab"] where app.buttons[name].exists {
            let f = app.buttons[name].frame
            print("OCCL>>> [\(stage)] keybar \(name)=\(f) minY=\(f.minY)")
            barTop = min(barTop, f.minY)
        }
        if barTop < .greatestFiniteMagnitude {
            let overlap = t.maxY - barTop
            print("OCCL>>> [\(stage)] OVERLAP = \(overlap)  (positive means the terminal runs under the bar)")
        }
    }

    private func createHost(_ app: XCUIApplication) throws {
        app.navigationBars.buttons["Add"].tap()
        app.buttons["New Host"].tap()

        let label = app.textFields["Label"]
        XCTAssertTrue(label.waitForExistence(timeout: 5), app.debugDescription)
        label.tap()
        label.typeText("mac")
        let addr = app.textFields["Address"]
        addr.tap()
        addr.typeText("localhost")

        // Create the credentials (username + generated key). The host editor
        // called these "Identity" until the rename to "Credentials".
        // The form is longer than the screen: scroll to it.
        let newCreds = app.buttons["New Credentials"]
        if app.buttons["Dismiss Keyboard"].exists { app.buttons["Dismiss Keyboard"].tap() }
        // iPad: the form sheet fits once the software keyboard is down, and
        // the rows under it are not even created until then.
        let hideKey = app.keyboards.buttons.matching(NSPredicate(format:
            "label CONTAINS[c] 'hide keyboard' OR label CONTAINS[c] 'dismiss'")).firstMatch
        if !(newCreds.exists && newCreds.isHittable), hideKey.exists { hideKey.tap(); sleep(1) }
        for _ in 0..<6 where !(newCreds.exists && newCreds.isHittable) {
            // Drag the form itself (collectionViews.firstMatch is the host
            // list behind the sheet, and a swipe on a text field selects).
            // The "Use Mosh" switch this used to start from became the
            // Protocol picker; a section header is plain text on both idioms.
            let anchor = app.staticTexts["Connection"].firstMatch
            let from = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -400)))
        }
        newCreds.tap()
        let idLabel = app.textFields["Label"]
        XCTAssertTrue(idLabel.waitForExistence(timeout: 5), app.debugDescription)
        idLabel.tap()
        idLabel.typeText("john")
        let user = app.textFields["Username"]
        user.tap()
        user.typeText("john")
        app.segmentedControls.buttons["Key"].tap()
        // The key Picker (menu style) currently reads "None".
        let keyPicker = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'None' OR value CONTAINS 'None'")).firstMatch
        XCTAssertTrue(keyPicker.waitForExistence(timeout: 5), app.debugDescription)
        keyPicker.tap()
        let verifyKey = app.buttons["verify"]
        XCTAssertTrue(verifyKey.waitForExistence(timeout: 5), app.debugDescription)
        verifyKey.tap()
        app.navigationBars.buttons["Save"].tap()

        // Back in the host editor: pick the identity.
        let idPicker = app.buttons.matching(
            // NOT the bare 'Credentials' segment of the host list: on iPad it
            // stays hittable beside the form sheet, and tapping it dismisses
            // the sheet.
            NSPredicate(format: "(label CONTAINS 'Credentials' OR label CONTAINS 'None') AND NOT label CONTAINS 'New' AND label != 'Credentials'")).firstMatch
        XCTAssertTrue(idPicker.waitForExistence(timeout: 5), app.debugDescription)
        idPicker.tap()
        let johnItem = app.buttons["john"].firstMatch
        XCTAssertTrue(johnItem.waitForExistence(timeout: 5), app.debugDescription)
        johnItem.tap()
        app.navigationBars.buttons["Save"].tap()
    }

    /// Absolute screen point at the centre of `frame`, for presses that must
    /// not re-resolve an element query.
    private func point(_ app: XCUIApplication, in frame: CGRect) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
    }

    /// SFTP upload and tap-to-act, end to end against the Mac. Needs the
    /// fixture from SKILL.md ("SFTP upload"): ~/pockterm-upload-e2e on the Mac
    /// and zz-upload-{a,b,c}.txt in the simulator's On My iPhone.
    func testSFTPUpload() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        let browse = app.buttons["Browse Files"]
        XCTAssertTrue(browse.waitForExistence(timeout: 10), app.debugDescription)
        browse.tap()
        XCTAssertTrue(app.navigationBars["mac"].waitForExistence(timeout: 15), app.debugDescription)
        let folder = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'pockterm-upload-e2e'")).firstMatch
        scrollTo(folder, in: app)
        folder.tap()
        let upload = app.buttons["Upload"]
        XCTAssertTrue(upload.waitForExistence(timeout: 10), "no Upload button: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "s1-folder")

        // A tap on a file opens its actions.
        let filler = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'filler-01.txt'")).firstMatch
        XCTAssertTrue(filler.waitForExistence(timeout: 5), app.debugDescription)
        filler.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 5), "tap didn't open file actions")
        XCTAssertTrue(app.buttons["Download"].exists)
        attach(app, name: "s2-file-actions")
        dismissMenu(app)

        // A folder's ⋯ opens the same actions (minus Download).
        app.buttons["Actions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 5), "⋯ didn't open folder actions")
        XCTAssertFalse(app.buttons["Download"].exists)
        attach(app, name: "s3-folder-actions")
        dismissMenu(app)

        // What a long press does now, for the record.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'filler-02.txt'")).firstMatch
            .press(forDuration: 1.5)
        Thread.sleep(forTimeInterval: 1)
        print("LONG_PRESS_OPENS_MENU=\(app.buttons["Rename"].exists)")
        attach(app, name: "s4-after-long-press")
        dismissMenu(app)

        // Two files, one clashing: Keep Both.
        pickFiles(["zz-upload-a.txt", "zz-upload-b.txt"], in: app)
        let clash = app.alerts["“zz-upload-a.txt” already exists here"]
        XCTAssertTrue(clash.waitForExistence(timeout: 10), "no clash question: \(app.debugDescription)")
        attach(app, name: "s5-clash")
        clash.buttons["Keep Both"].tap()
        XCTAssertTrue(app.staticTexts["Uploaded 2 files"].waitForExistence(timeout: 20),
                      "no confirmation: \(app.debugDescription)")
        attach(app, name: "s6-uploaded-keep-both")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'zz-upload-b.txt'")).firstMatch.isHittable,
            "listing didn't scroll to the upload")
    }

    /// Stage 2 of the SFTP upload check: Replace, a photo from the library,
    /// and an upload the server refuses (into the read-only folder "ro").
    func testSFTPUploadReplacePhotoFailure() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        app.buttons["Browse Files"].tap()
        XCTAssertTrue(app.navigationBars["mac"].waitForExistence(timeout: 15), app.debugDescription)
        let folder = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'pockterm-upload-e2e'")).firstMatch
        scrollTo(folder, in: app)
        folder.tap()
        XCTAssertTrue(app.buttons["Upload"].waitForExistence(timeout: 10), app.debugDescription)

        // Replace overwrites, and adds no " 2" copy.
        pickFiles(["zz-upload-c.txt"], in: app)
        let clash = app.alerts["“zz-upload-c.txt” already exists here"]
        XCTAssertTrue(clash.waitForExistence(timeout: 10), "no clash question: \(app.debugDescription)")
        clash.buttons["Replace"].tap()
        XCTAssertTrue(app.staticTexts["Uploaded “zz-upload-c.txt”"].waitForExistence(timeout: 20),
                      "no confirmation: \(app.debugDescription)")
        attach(app, name: "t1-replaced")

        // A photo from the library.
        app.buttons["Upload"].tap()
        let photos = app.buttons["Photos & Videos…"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5), app.debugDescription)
        photos.tap()
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "t2-photo-picker")
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        // The picker runs out of process and reports its thumbnails as not
        // hittable, so tap the thumbnail's centre by position.
        if photo.waitForExistence(timeout: 5) {
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else {
            print("PHOTO_TREE>>>\(app.debugDescription)<<<PHOTO_TREE")
            XCTFail("no photo in picker")
        }
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "t3-photo-selected")
        // The photo picker's confirm button: identifier "Add", label "Done".
        let confirm = app.buttons.matching(
            NSPredicate(format: "identifier == 'Add' AND label == 'Done'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no picker Done: \(app.debugDescription)")
        confirm.tap()
        let uploadedPhoto = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Uploaded'")).firstMatch
        XCTAssertTrue(uploadedPhoto.waitForExistence(timeout: 30), "photo upload never confirmed: \(app.debugDescription)")
        print("PHOTO_CONFIRMATION=\(uploadedPhoto.label)")
        attach(app, name: "t4-photo-uploaded")

        // The server refuses a write into the read-only folder.
        let ro = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'ro,'")).firstMatch
        scrollUpTo(ro, in: app)
        ro.tap()
        Thread.sleep(forTimeInterval: 2)
        pickFiles(["zz-upload-b.txt"], in: app)
        let failed = app.alerts["Upload Failed"]
        XCTAssertTrue(failed.waitForExistence(timeout: 20), "no failure alert: \(app.debugDescription)")
        attach(app, name: "t5-upload-failed")
        print("FAILURE_TEXT=\(failed.staticTexts.allElementsBoundByIndex.map(\.label))")
        failed.buttons["OK"].tap()
    }

    private func scrollUpTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<20 where !(element.exists && element.isHittable) {
            app.swipeDown()
        }
        XCTAssertTrue(element.exists && element.isHittable, "never found \(element): \(app.debugDescription)")
    }

    /// Upload → Files… → On My iPhone → the named files → Open.
    private func pickFiles(_ names: [String], in app: XCUIApplication) {
        app.buttons["Upload"].tap()
        let files = app.buttons["Files…"]
        XCTAssertTrue(files.waitForExistence(timeout: 5), app.debugDescription)
        files.tap()
        Thread.sleep(forTimeInterval: 3)
        // The picker shows names without their extensions.
        let stems = names.map { ($0 as NSString).deletingPathExtension }
        let first = app.cells.matching(NSPredicate(format: "label CONTAINS %@", stems[0])).firstMatch
        let onMyPhone = app.cells["DOC.sidebar.item.On My iPhone"]
        if !first.waitForExistence(timeout: 2) {
            // The picker opens wherever it was last: Recents, a folder, or Browse.
            let browseTab = app.tabBars.buttons["Browse"].firstMatch
            if !onMyPhone.exists, browseTab.exists { browseTab.tap(); Thread.sleep(forTimeInterval: 1) }
            let back = app.buttons["Back"]
            if !onMyPhone.exists, back.exists { back.firstMatch.tap(); Thread.sleep(forTimeInterval: 1) }
            XCTAssertTrue(onMyPhone.waitForExistence(timeout: 5), "no On My iPhone: \(app.debugDescription)")
            onMyPhone.tap()
        }
        XCTAssertTrue(first.waitForExistence(timeout: 5), "file not in picker: \(app.debugDescription)")
        attach(app, name: "picker-before-select")
        for stem in stems {
            app.cells.matching(NSPredicate(format: "label CONTAINS %@", stem)).firstMatch.tap()
        }
        attach(app, name: "picker-selected")
        let open = app.buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<20 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(element.exists && element.isHittable, "never found \(element): \(app.debugDescription)")
    }

    /// Closes an open menu by tapping the navigation bar's title area.
    private func dismissMenu(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        Thread.sleep(forTimeInterval: 0.7)
    }

    /// Glasses mode. Run on the simulator from scripts/make-glasses-simulator,
    /// which has its external display attached from boot. The host watches
    /// the glasses with `simctl io … --display=external` and reads the size
    /// files this writes on the Mac (the SSH target is the Mac itself).
    /// Unplugging can't be simulated; the no-display path is tested on an
    /// ordinary simulator.
    func testGlassesMode() throws {
        let app = XCUIApplication()
        // Start from the default glasses size every run. It's remembered, and
        // each run's Larger taps would otherwise creep it up to the maximum.
        app.launchArguments += ["-glassesFontSize", "18"]
        app.launch()
        try connectToMac(app)

        // Phone: files and keyboard, no terminal, no Files button.
        let sizeMenu = app.buttons["Text Size on Glasses"]
        XCTAssertTrue(sizeMenu.waitForExistence(timeout: 10), "not in glasses mode: \(app.debugDescription)")
        XCTAssertFalse(app.buttons["Browse Files"].exists, "Files button shown in glasses mode")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard in glasses mode")
        attach(app, name: "g1-phone-files-and-keyboard")

        // Typing lands in the terminal on the glasses. stty prints "rows cols".
        app.typeText("stty size > /tmp/pockterm-glasses-size\n")
        glassesCheckpoint("typed")

        // Larger glasses text means fewer columns.
        sizeMenu.tap()
        let larger = app.buttons["Larger Text on Glasses"]
        XCTAssertTrue(larger.waitForExistence(timeout: 5), app.debugDescription)
        larger.tap(); larger.tap(); larger.tap()
        // Close the menu with a tap outside it, as a person would. It stays
        // open between taps by design, and an open menu swallows the next
        // keystrokes. The status bar doesn't reach the app; the far-left edge
        // is outside the menu, and a first tap outside a menu only closes it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssertTrue(larger.waitForNonExistence(timeout: 5), "size menu didn't close")
        app.typeText("stty size > /tmp/pockterm-glasses-size-larger\n")
        glassesCheckpoint("larger")

        // Hide the keyboard and bring it back from the top bar.
        app.buttons["Hide Keyboard"].tap()
        let show = app.buttons["Show Keyboard"]
        XCTAssertTrue(show.waitForExistence(timeout: 5), "no Show Keyboard button: \(app.debugDescription)")
        show.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "keyboard didn't come back")
        attach(app, name: "g2-keyboard-back")

        // Paste: the system Paste button in the top bar, since there's no
        // terminal on the phone to long-press.
        UIPasteboard.general.string = "echo PASTED-ON-GLASSES > /tmp/pockterm-glasses-pasted"
        let paste = app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "no Paste button: \(app.debugDescription)")
        paste.tap()
        app.typeText("\n")
        glassesCheckpoint("pasted")

        // Scrollback: the key bar's PgUp pages the terminal on the glasses.
        app.typeText("seq 1 150\n")
        glassesCheckpoint("seq")
        let pgUp = app.buttons["PgUp"]
        if !pgUp.isHittable { app.buttons["esc"].swipeLeft() }
        pgUp.tap()
        glassesCheckpoint("scrolled-back")   // glasses: lower numbers, no prompt
        app.buttons["PgDn"].tap()
        glassesCheckpoint("scrolled-forward")
        app.typeText("tty > /tmp/pockterm-glasses-tty-1\n")

        // This session's browser goes up a folder, to see it's kept. ".." is
        // always the first row; a folder in the home directory can be far
        // enough down the list that its row doesn't exist yet.
        let up = app.staticTexts[".."]
        XCTAssertTrue(up.waitForExistence(timeout: 5), app.debugDescription)
        up.tap()
        XCTAssertTrue(app.staticTexts["/Users"].waitForExistence(timeout: 10),
                      "browser didn't go up: \(app.debugDescription)")

        // Review Focus 1: a second session. The glasses follow the switch.
        app.buttons["New Session"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
        Thread.sleep(forTimeInterval: 4)
        app.typeText("echo SECOND-SESSION; stty size > /tmp/pockterm-glasses-second; tty > /tmp/pockterm-glasses-tty-2\n")
        glassesCheckpoint("second-session")

        // Back to the first by its chip: the glasses show it again, typing
        // goes to its shell, and its browser is still in the folder, which
        // means the browser (and any transfer in it) wasn't torn down.
        tabChip(app, at: 0).tap()
        XCTAssertTrue(app.staticTexts["/Users"].waitForExistence(timeout: 10),
                      "first session's browser lost its folder: \(app.debugDescription)")
        app.typeText("tty > /tmp/pockterm-glasses-tty-1b\n")
        glassesCheckpoint("first-again")
        attach(app, name: "g2b-first-session-again")
        tabChip(app, at: 1).tap()
        Thread.sleep(forTimeInterval: 2)

        // Review Focus 5: the shell ends. The phone shows Session Closed.
        app.typeText("exit\n")
        XCTAssertTrue(app.staticTexts["Session Closed"].waitForExistence(timeout: 10),
                      "no Session Closed on the phone: \(app.debugDescription)")
        attach(app, name: "g3-session-closed")
        glassesCheckpoint("closed")
        app.buttons["Close Session"].firstMatch.tap()

        // Minimize: the glasses go idle. Restore: the terminal comes back.
        let minimize = app.buttons["Minimize"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 5), app.debugDescription)
        minimize.tap()
        glassesCheckpoint("minimized")
        let pill = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Resume session'")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), app.debugDescription)
        pill.tap()
        XCTAssertTrue(sizeMenu.waitForExistence(timeout: 5), "didn't restore into glasses mode")
        glassesCheckpoint("restored")

        // Review Focus 4: hardware keys reach the terminal through the proxy.
        // Lines are run with the soft keyboard's return: XCUITest's hardware
        // Return (and its Control modifier) don't reach the terminal even in
        // plain phone mode (measured), and .enter is keypad Enter, which
        // sends ETX and cancels the line.
        app.typeText("echo HW-KEYS\n")
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeText("\n")
        app.typeKey("l", modifierFlags: [])
        app.typeKey("s", modifierFlags: [])
        app.typeText(" /tmp\n")
        glassesCheckpoint("hardware-keys")   // glasses: HW-KEYS twice, then a listing of /tmp

        // Review Focus 2: closing the last session leaves nothing behind.
        app.buttons["Close Session"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Connections")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "keyboard left up with no session")
        attach(app, name: "g5-all-closed")
    }

    /// Glasses mode on iOS 27, where the glasses scene comes from the scene
    /// accessory that GlassesSceneAccessory registers instead of the
    /// Info.plist. Run it on an iOS 27 glasses simulator whose display was
    /// plugged in after boot (`simctl io <udid> screenConfig --display=2 power
    /// off`, then `on`). A display attached from boot ends up "Unknown" to
    /// SpringBoard and never reaches any app. The host screenshots the glasses
    /// at each checkpoint, and powers the display off at GLASSES_UNPLUG and
    /// back on at GLASSES_PLUG.
    func testGlassesSceneAccessory() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-glassesFontSize", "18"]
        app.launch()
        try connectToMac(app)

        // The terminal's cover is up, and the glasses still get the terminal.
        let sizeMenu = app.buttons["Text Size on Glasses"]
        XCTAssertTrue(sizeMenu.waitForExistence(timeout: 10), "not in glasses mode: \(app.debugDescription)")
        app.typeText("stty size > /tmp/pockterm-glasses-size\n")
        glassesCheckpoint("terminal")

        // Unplugged: the phone takes the terminal back.
        print("GLASSES_UNPLUG")
        XCTAssertTrue(sizeMenu.waitForNonExistence(timeout: 120), "still in glasses mode after unplugging")
        attach(app, name: "a1-unplugged")

        // Plugged back in: glasses mode again.
        print("GLASSES_PLUG")
        XCTAssertTrue(sizeMenu.waitForExistence(timeout: 120), "glasses mode didn't come back")
        glassesCheckpoint("replugged")

        // Minimized: the cover goes, the glasses stay connected and go idle.
        app.buttons["Minimize"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Connections")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        glassesCheckpoint("minimized")
    }

    /// The session chips under the top bar, left to right. Every session to
    /// the Mac has the same title, so they're found by identifier.
    private func tabChip(_ app: XCUIApplication, at index: Int) -> XCUIElement {
        let chips = app.staticTexts.matching(identifier: "session-tab")
            .allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertGreaterThan(chips.count, index, "no chip \(index): \(app.debugDescription)")
        return chips[index]
    }

    /// Plain phone mode, no display: switching sessions by their chips shows
    /// each session's own terminal and types into its own shell. The host
    /// compares the ttys written to /tmp/pockterm-tab-*.
    func testPhoneSessionSwitching() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        typeIntoTerminal(app, "tty > /tmp/pockterm-tab-1\n")

        app.buttons["New Session"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
        Thread.sleep(forTimeInterval: 4)
        typeIntoTerminal(app, "tty > /tmp/pockterm-tab-2\n")
        attach(app, name: "t1-second-session")

        tabChip(app, at: 0).tap()
        Thread.sleep(forTimeInterval: 2)
        print("PHONE_SWITCH keyboard up after switch: \(app.keyboards.firstMatch.exists)")
        typeIntoTerminal(app, "tty > /tmp/pockterm-tab-1b\n")
        attach(app, name: "t2-first-session-again")
    }

    /// The Credentials pane under Connections: list, edit a username, add a
    /// password credential, and delete it after the confirmation. The host
    /// checks the store afterwards.
    /// The assistant on a self-hosted model server (issue #51). Needs
    /// TEST_RUNNER_SELF_HOSTED_ADDRESS (e.g. the Mac's LAN address with Ollama
    /// on it, started with OLLAMA_HOST=0.0.0.0:<port>) and
    /// TEST_RUNNER_SELF_HOSTED_MODEL. The model is asked to run a command over
    /// the real SSH session; the host checks /tmp/pockterm-local-llm afterwards.
    func testSelfHostedAssistant() throws {
        let env = ProcessInfo.processInfo.environment
        let address = try XCTUnwrap(env["SELF_HOSTED_ADDRESS"], "set TEST_RUNNER_SELF_HOSTED_ADDRESS")
        let model = try XCTUnwrap(env["SELF_HOSTED_MODEL"], "set TEST_RUNNER_SELF_HOSTED_MODEL")
        let app = XCUIApplication()
        app.launch()

        app.openTab("Settings")
        app.collectionViews.buttons.matching(NSPredicate(format: "label CONTAINS 'AI Assistant'")).firstMatch.tap()
        let provider = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Provider'")).firstMatch
        XCTAssertTrue(provider.waitForExistence(timeout: 10), app.debugDescription)
        provider.tap()
        let selfHosted = app.buttons["Self-Hosted"]
        XCTAssertTrue(selfHosted.waitForExistence(timeout: 5), app.debugDescription)
        selfHosted.tap()

        let field = app.textFields["Server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
        field.tap()
        if let old = field.value as? String, !old.isEmpty, old != "http://192.168.1.20:11434" {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(address)
        app.buttons["Save and Find Models"].tap()
        let found = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Connected.'")).firstMatch
        let ok = found.waitForExistence(timeout: 60)
        attach(app, name: "selfhosted-1-server")
        XCTAssertTrue(ok, "no models found: \(app.debugDescription)")
        print("SELFHOSTED_FOUND>>>\(found.label)<<<")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model'")).firstMatch.tap()
        let row = app.buttons[model]
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()

        let approval = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Approval'")).firstMatch
        XCTAssertTrue(approval.waitForExistence(timeout: 5))
        approval.tap()
        app.buttons["Auto-run"].tap()
        attach(app, name: "selfhosted-2-settings")

        try connectToMac(app)
        app.buttons["AI Assistant"].tap()
        let prompt = app.textFields["Ask the assistant…"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10), app.debugDescription)
        prompt.tap()
        prompt.typeText("/no_think Use the run_command tool to run exactly this command: echo LOCAL-LLM-OK > /tmp/pockterm-local-llm")
        // The field takes several lines, so a typed newline doesn't send.
        app.buttons["Send"].tap()

        // The Mac's own file is visible to the simulator's test runner.
        let deadline = Date().addingTimeInterval(240)
        var content = ""
        while Date() < deadline {
            content = (try? String(contentsOfFile: "/tmp/pockterm-local-llm", encoding: .utf8)) ?? ""
            if content.contains("LOCAL-LLM-OK") { break }
            Thread.sleep(forTimeInterval: 3)
        }
        Thread.sleep(forTimeInterval: 8)
        attach(app, name: "selfhosted-3-assistant")
        print("SELFHOSTED_FILE>>>\(content)<<<")
        XCTAssertTrue(content.contains("LOCAL-LLM-OK"), "the command never ran")
    }

    /// The Google (Gemini) provider against Google's real endpoint, with a
    /// made-up key: Test Connection must reach Google and come back with the
    /// app's "key rejected" message, not raw JSON. Removes the key afterwards.
    func testGoogleProvider() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Settings")
        app.collectionViews.buttons.matching(NSPredicate(format: "label CONTAINS 'AI Assistant'")).firstMatch.tap()
        let provider = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Provider'")).firstMatch
        XCTAssertTrue(provider.waitForExistence(timeout: 10), app.debugDescription)
        provider.tap()
        let google = app.buttons["Google (Gemini)"]
        XCTAssertTrue(google.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, name: "google-0-picker")
        google.tap()
        XCTAssertTrue(app.staticTexts["Google (Gemini) API Key"].waitForExistence(timeout: 10), app.debugDescription)
        let model = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Model'")).firstMatch
        print("GOOGLE_MODEL>>>\(model.exists ? model.label : "none")<<<")
        print("GOOGLE_KEYLINK>>>\(app.buttons["Get an API key"].exists || app.links["Get an API key"].exists)<<<")

        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8), app.debugDescription)
        field.tap()
        field.typeText("not-a-real-google-key")
        let dismiss = app.buttons["Dismiss Keyboard"].firstMatch
        if dismiss.exists { dismiss.tap() } else { app.keyboards.buttons["return"].tap() }
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Save Key"].firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["Replace API key"].waitForExistence(timeout: 8), app.debugDescription)

        app.buttons["Test Connection"].firstMatch.tap()
        let rejected = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'API key was rejected'")).firstMatch
        let ok = rejected.waitForExistence(timeout: 30)
        attach(app, name: "google-1-tested")
        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("HTTP") || $0.contains("key") }
        print("GOOGLE_RESULT>>>\(ok) \(texts)<<<")

        let remove = app.buttons["Remove"].firstMatch
        if remove.waitForExistence(timeout: 5) {
            remove.tap()
            let confirm = app.buttons.matching(NSPredicate(format: "label == 'Remove'")).element(boundBy: 1)
            if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        }
        XCTAssertTrue(ok, "Test Connection did not report a rejected key")
    }

    func testCredentialsPane() throws {
        let app = XCUIApplication()
        app.launch()
        app.openTab("Connections")
        attach(app, name: "cred-0-hosts")
        app.segmentedControls.buttons["Credentials"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'john'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, name: "cred-1-list")

        // Edit: the username changes, nothing else does.
        row.tap()
        let username = app.textFields["Username"]
        XCTAssertTrue(username.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, name: "cred-2-edit")
        username.tap()
        username.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        username.typeText("johnny")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'johnny'")).firstMatch
            .waitForExistence(timeout: 5), app.debugDescription)
        attach(app, name: "cred-3-edited")

        // Add a password credential with the + button.
        app.navigationBars.buttons["New Credentials"].tap()
        app.textFields["Label"].tap(); app.textFields["Label"].typeText("temp")
        app.textFields["Username"].tap(); app.textFields["Username"].typeText("tmpuser")
        app.secureTextFields["Password"].tap(); app.secureTextFields["Password"].typeText("pw123")
        app.buttons["Save"].tap()
        // iOS offers to save the password to iCloud Keychain; that is the
        // system's, not ours.
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 4) { notNow.tap() }
        let temp = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'temp'")).firstMatch
        XCTAssertTrue(temp.waitForExistence(timeout: 5), app.debugDescription)
        attach(app, name: "cred-4-added")

        // Delete it by swipe, then confirm.
        temp.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        let confirm = app.sheets.buttons["Delete"].firstMatch
        if confirm.waitForExistence(timeout: 3) { confirm.tap() } else { app.buttons["Delete"].firstMatch.tap() }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(temp.exists, app.debugDescription)
        attach(app, name: "cred-5-deleted")
        print("CRED>>> done")
    }

    /// Two live sessions left idle long enough for the background tmux
    /// tracker to run in both, then typed into in turn. Each typed line
    /// writes a timestamp on the host, so a stall shows up as a gap.
    func testTwoSessionsStayResponsive() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        Thread.sleep(forTimeInterval: 4)
        typeIntoTerminal(app, "date +%s > /tmp/pockterm-two-1\n")
        app.buttons["New Session"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
        Thread.sleep(forTimeInterval: 6)
        attach(app, name: "two-1-second-open")
        typeIntoTerminal(app, "date +%s > /tmp/pockterm-two-2\n")
        print("TWO>>> idle 40s")
        Thread.sleep(forTimeInterval: 40)
        attach(app, name: "two-2-after-idle")
        tabChip(app, at: 0).tap()
        Thread.sleep(forTimeInterval: 2)
        typeIntoTerminal(app, "date +%s > /tmp/pockterm-two-3\n")
        tabChip(app, at: 1).tap()
        Thread.sleep(forTimeInterval: 2)
        typeIntoTerminal(app, "date +%s > /tmp/pockterm-two-4\n")
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "two-3-end")
        print("TWO>>> done")
    }

    /// The key bar's pinned Hide Keyboard chip must take the software
    /// keyboard down, and a tap on the terminal must bring it back.
    func testHideKeyboardButton() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        typeIntoTerminal(app, "echo up\n")
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "hk1-keyboard-up")
        let hide = app.buttons["Hide Keyboard"]
        XCTAssertTrue(hide.waitForExistence(timeout: 5), "no Hide Keyboard chip: \(app.debugDescription)")
        print("HIDEKB>>> chip frame=\(hide.frame) hittable=\(hide.isHittable)")
        hide.tap()
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "hk2-after-hide")
        print("HIDEKB>>> keyboard after tap: \(app.keyboards.firstMatch.exists)")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "keyboard still up after Hide Keyboard")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "keyboard didn't come back")
        attach(app, name: "hk3-back")
    }

    /// Issue #39: the Customize key at the end of the key bar opens Key Bar
    /// settings over the terminal, and Done goes back to the session.
    func testKeyBarCustomizeKey() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        typeIntoTerminal(app, "echo up\n")
        Thread.sleep(forTimeInterval: 1)
        let customize = app.buttons["Customize Key Bar"]
        XCTAssertTrue(customize.waitForExistence(timeout: 5), "no Customize key: \(app.debugDescription)")
        // It is the last key, so swipe the bar to the end the way a user would.
        let esc = app.buttons["esc"]
        for _ in 0..<4 where !customize.isHittable {
            esc.swipeLeft()
            Thread.sleep(forTimeInterval: 0.5)
        }
        // Hittable can mean half under the Hide Keyboard chip; finish the scroll.
        app.buttons["F1"].swipeLeft()
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "kc1-customize-visible")
        print("CUSTOMIZE>>> frame=\(customize.frame) hittable=\(customize.isHittable)")
        customize.tap()
        XCTAssertTrue(app.navigationBars["Key Bar"].waitForExistence(timeout: 5),
                      "Key Bar settings didn't open: \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["On the Key Bar"].exists, app.debugDescription)
        attach(app, name: "kc2-settings")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Key Bar"].waitForNonExistence(timeout: 5))
        attach(app, name: "kc3-back")
    }

    /// Cmd-V from a hardware keyboard must paste into the terminal, in glasses
    /// mode and on the phone alike. The host checks /tmp/pockterm-cmdv.
    func testCmdVPaste() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        let glasses = app.buttons["Text Size on Glasses"].waitForExistence(timeout: 5)
        print("CMDV>>> glasses mode: \(glasses)")
        if !glasses { typeIntoTerminal(app, "\n") }
        UIPasteboard.general.string = "echo CMDV-PASTED > /tmp/pockterm-cmdv"
        app.typeKey("v", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 1)
        app.typeText("\n")
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "cmdv-after")
    }

    /// Which hardware keys reach the app in glasses mode.
    func testGlassesHardwareKeys() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        print("KEYS>>> letter"); app.typeKey("x", modifierFlags: []); Thread.sleep(forTimeInterval: 1)
        print("KEYS>>> arrow"); app.typeKey(.leftArrow, modifierFlags: []); Thread.sleep(forTimeInterval: 1)
        UIPasteboard.general.string = "PASTED"
        print("KEYS>>> cmdv"); app.typeKey("v", modifierFlags: .command); Thread.sleep(forTimeInterval: 1)
        print("KEYS>>> cmda"); app.typeKey("a", modifierFlags: .command); Thread.sleep(forTimeInterval: 1)
    }

    /// Ctrl and Meta from a hardware keyboard in glasses mode, before and
    /// after Ctrl-Space switches input source (the sim's list has Zhuyin
    /// second). Bytes land in `/tmp/pockterm-keys`: expect 03 1b 78 41 each
    /// round, 41/42 being the round markers; a 00 means Ctrl-Space reached
    /// the shell instead of switching.
    func testGlassesCtrlMetaUnderInputSources() throws {
        try? FileManager.default.removeItem(atPath: "/tmp/pockterm-keys")
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("stty -icanon -isig -echo min 1; cat > /tmp/pockterm-keys\n")
        Thread.sleep(forTimeInterval: 2)
        func round(_ marker: String) {
            app.typeKey("c", modifierFlags: .control); Thread.sleep(forTimeInterval: 0.5)
            app.typeKey("x", modifierFlags: .option); Thread.sleep(forTimeInterval: 0.5)
            app.typeKey(marker, modifierFlags: .shift); Thread.sleep(forTimeInterval: 1)
        }
        round("a")
        app.typeKey(" ", modifierFlags: .control); Thread.sleep(forTimeInterval: 1.5)
        attach(app, name: "keys-after-switch")
        round("b")
        Thread.sleep(forTimeInterval: 2)
        let data = (try? Data(contentsOf: URL(fileURLWithPath: "/tmp/pockterm-keys"))) ?? Data()
        print("KEYS>>>" + data.map { String(format: "%02x", $0) }.joined(separator: " ") + "<<<")
    }

    /// Bluetooth mouse off by default with glasses connected: the trackpad
    /// shows a banner, Use Mouse brings up Mouse Mode (which asks iOS for the
    /// pointer lock), typing still reaches the terminal, and Use Trackpad goes
    /// back. Launched with `-fakeMouseConnected YES`: the sim has no GCMouse.
    func testGlassesMouseMode() throws {
        try? FileManager.default.removeItem(atPath: "/tmp/pockterm-mousemode")
        let app = XCUIApplication()
        app.launchArguments += ["-fakeMouseConnected", "YES"]
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        let useMouse = app.buttons["glasses-use-mouse"]
        let back = app.buttons["glasses-use-trackpad"]
        // Left on by an earlier run: Mouse Mode is up on its own; go back first.
        if back.waitForExistence(timeout: 6) {
            print("MOUSEMODE>>> setting was on: Mouse Mode came up by itself")
            back.tap()
        }
        XCTAssertTrue(useMouse.waitForExistence(timeout: 10), "no banner: \(app.debugDescription)")
        attach(app, name: "mm-1-banner")
        useMouse.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 10), "no Mouse Mode: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 2)
        print("MOUSEMODE>>> lock line: \(app.staticTexts["glasses-mouse-lock-state"].label)")
        attach(app, name: "mm-2-mouse-mode")
        app.typeKey("e", modifierFlags: []); app.typeText("cho typed-in-mouse-mode > /tmp/pockterm-mousemode\n")
        Thread.sleep(forTimeInterval: 2)
        back.tap()
        XCTAssertTrue(useMouse.waitForExistence(timeout: 10), "banner didn't come back: \(app.debugDescription)")
        attach(app, name: "mm-3-back")
        let typed = (try? String(contentsOfFile: "/tmp/pockterm-mousemode", encoding: .utf8)) ?? "nil"
        print("MOUSEMODE>>> typed=\(typed.trimmingCharacters(in: .whitespacesAndNewlines))")
        XCTAssertEqual(typed.trimmingCharacters(in: .whitespacesAndNewlines), "typed-in-mouse-mode")
    }

    /// A Bluetooth mouse in Mouse Mode, as an iPhone delivers it: the pointer
    /// hovers, then the click arrives as a touch (`-fakeMousePointer YES`
    /// makes each tap do both). A program on the Mac with SGR mouse reporting
    /// on must get a press and a release at the top-left cell (the phone's
    /// top edge reaches the glasses' top row), the middle, and the bottom-left
    /// cell. Raw bytes land in `/tmp/pockterm-clicks`, `stty size` in
    /// `/tmp/pockterm-size`.
    func testGlassesMouseModeClicks() throws {
        for f in ["/tmp/pockterm-clicks", "/tmp/pockterm-size"] { try? FileManager.default.removeItem(atPath: f) }
        let app = XCUIApplication()
        app.launchArguments += ["-fakeMouseConnected", "YES", "-fakeMousePointer", "YES"]
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        let useMouse = app.buttons["glasses-use-mouse"]
        let back = app.buttons["glasses-use-trackpad"]
        if back.waitForExistence(timeout: 6) { back.tap() }
        XCTAssertTrue(useMouse.waitForExistence(timeout: 10), "no banner: \(app.debugDescription)")
        // Mouse reporting on, every byte to a file, before Mouse Mode takes
        // the keyboard over.
        app.typeText("stty size > /tmp/pockterm-size; printf '\\033[?1000h\\033[?1006h'; stty -icanon -isig -echo min 1; cat > /tmp/pockterm-clicks\n")
        Thread.sleep(forTimeInterval: 2)
        useMouse.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 10), "no Mouse Mode: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 2)
        // The phone's window: in glasses mode the first is the glasses'.
        let window = app.windows.containing(.button, identifier: "glasses-use-trackpad").firstMatch
        print("CLICKS>>> phone window \(window.frame)")
        func click(_ x: CGFloat, _ y: CGFloat) {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        click(0.02, 0.04)   // above the safe area: the top-left cell
        click(0.5, 0.5)
        // Below the safe area (the last row), but above the home indicator's
        // strip (the bottom 34 pt), where iOS keeps touches for its home gesture.
        click(0.015, 0.95)   // bottom-left: the bottom-right cell is the Keyboard button
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "clicks-mouse-mode")
        back.tap()
        XCTAssertTrue(useMouse.waitForExistence(timeout: 10), "Use Trackpad didn't go back: \(app.debugDescription)")

        let size = ((try? String(contentsOfFile: "/tmp/pockterm-size", encoding: .utf8)) ?? "")
            .split(separator: " ").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let raw = (try? String(contentsOfFile: "/tmp/pockterm-clicks", encoding: .utf8)) ?? ""
        print("CLICKS>>> size=\(size) raw=\(raw.debugDescription)")
        XCTAssertEqual(size.count, 2, "no stty size")
        guard size.count == 2 else { return }
        let (rows, cols) = (size[0], size[1])
        // ESC [ < button ; col ; row M|m
        let events = raw.components(separatedBy: "\u{1B}[<").dropFirst().compactMap { event -> (Int, Int, Character)? in
            guard let end = event.firstIndex(where: { $0 == "M" || $0 == "m" }) else { return nil }
            let parts = event[..<end].split(separator: ";").compactMap { Int($0) }
            guard parts.count == 3, parts[0] == 0 else { return nil }
            return (parts[1], parts[2], event[end])
        }
        let presses = events.filter { $0.2 == "M" }.map { ($0.0, $0.1) }
        let releases = events.filter { $0.2 == "m" }
        XCTAssertEqual(presses.count, 3, "presses \(presses)")
        XCTAssertEqual(releases.count, 3, "releases \(releases.count)")
        guard presses.count == 3 else { return }
        XCTAssertEqual(presses[0].0, 1, "top-left col")
        XCTAssertEqual(presses[0].1, 1, "top-left row: the top of the glasses")
        XCTAssertTrue(abs(presses[1].0 - cols / 2) <= 2 && abs(presses[1].1 - rows / 2) <= 2, "middle \(presses[1]) of \(cols)x\(rows)")
        XCTAssertEqual(presses[2].0, 1, "bottom-left col")
        XCTAssertEqual(presses[2].1, rows, "bottom-left row")
    }

    /// Glasses mode, Cmd-V after the phone has been touched elsewhere: a tap
    /// in the file list, then with the keyboard hidden.
    func testCmdVPasteAfterFocusMoves() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        // cat takes the pastes as plain lines, with no bracketed-paste markers.
        app.typeText("cat > /tmp/pockterm-cmdv-raw\n")
        Thread.sleep(forTimeInterval: 1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        Thread.sleep(forTimeInterval: 1)
        print("CMDV>>> after list tap keyboard=\(app.keyboards.firstMatch.exists)")
        attach(app, name: "cmdv-list-tap")
        UIPasteboard.general.string = "AFTER-TAP\n"
        app.typeKey("v", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 2)
        let hide = app.buttons["Hide Keyboard"]
        if hide.exists { hide.firstMatch.tap() }
        Thread.sleep(forTimeInterval: 1)
        print("CMDV>>> after hide keyboard=\(app.keyboards.firstMatch.exists)")
        attach(app, name: "cmdv-hidden")
        UIPasteboard.general.string = "AFTER-HIDE\n"
        app.typeKey("v", modifierFlags: .command)
        Thread.sleep(forTimeInterval: 2)
    }

    // MARK: fish as the login shell (see "fish login shell" in SKILL.md).
    // `/tmp/pockterm-fish-probe` is written by the host; its lines read the
    // same in every shell, unlike `$$` and `$PPID`.

    private func fishProbe(_ app: XCUIApplication, _ name: String) -> [String: String] {
        let path = "/tmp/pockterm-fish-\(name)"
        try? FileManager.default.removeItem(atPath: path)
        typeIntoTerminal(app, "/tmp/pockterm-fish-probe \(name)\n")
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !FileManager.default.fileExists(atPath: path) { Thread.sleep(forTimeInterval: 0.3) }
        Thread.sleep(forTimeInterval: 0.5)
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        print("FISH>>> \(name): \(text.replacingOccurrences(of: "\n", with: " | "))")
        return Dictionary(text.split(separator: "\n").map { line in
            let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
            return (kv[0], kv.count > 1 ? kv[1] : "")
        }, uniquingKeysWith: { a, _ in a })
    }

    /// The host drops the connection once `<prefix>1` appears.
    private func dropAndReturn(_ app: XCUIApplication, prefix: String) {
        let before = fishProbe(app, "\(prefix)1")
        attach(app, name: "fish-\(prefix)-1-before-drop")
        let reconnecting = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Reconnecting…")).firstMatch
        XCTAssertTrue(reconnecting.waitForExistence(timeout: 60), "never saw the drop")
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, reconnecting.exists { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 5)
        let after = fishProbe(app, "\(prefix)2")
        attach(app, name: "fish-\(prefix)-2-after-reconnect")
        XCTAssertTrue(before["shell"]?.contains("fish") == true, "\(before)")
        XCTAssertFalse((before["tmux"] ?? "").isEmpty, "not in tmux: \(before)")
        XCTAssertEqual(before["pid"], after["pid"], "came back to a different shell")
        XCTAssertEqual(before["session"], after["session"])
        app.buttons["Close Session"].firstMatch.tap()
    }

    func testFishReopenInTmux() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        Thread.sleep(forTimeInterval: 4)
        dropAndReturn(app, prefix: "auto")
    }

    func testFishFollowsTmuxStartedByHand() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        typeIntoTerminal(app, "tmux new -A -s \"it's mine\"\n")
        Thread.sleep(forTimeInterval: 2)
        dropAndReturn(app, prefix: "hand")
    }

    func testFishMosh() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        let first = fishProbe(app, "mosh1")
        XCTAssertTrue(first["parent"]?.contains("mosh-server") == true, "\(first)")
        XCTAssertTrue(first["shell"]?.contains("fish") == true, "\(first)")
        typeIntoTerminal(app, "clear; echo SCREEN-(math 7 x 8) $version\n")
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "fish-mosh-1-echo")
        typeIntoTerminal(app, "exit\n")
        XCTAssertTrue(app.staticTexts["Session Closed"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Close Session"].firstMatch.tap()
        try connectToMac(app)
        let second = fishProbe(app, "mosh2")
        XCTAssertTrue(second["parent"]?.contains("mosh-server") == true, "\(second)")
        app.buttons["Close Session"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 5)
    }

    /// Types into the phone's terminal, tapping it first if the keyboard is down.
    /// A host with Use Mosh on (set `ZUSEMOSH=1` on the `mac` host first):
    /// signs in over SSH, starts mosh-server on the Mac, and runs the shell
    /// over UDP. The shell's parent process is the proof: under mosh it is
    /// mosh-server, under plain SSH it would be sshd. Then `exit` must end
    /// the session in the app and leave no mosh-server behind.
    func testMoshSession() throws {
        for f in ["parent", "typed", "tmout", "args"] { try? FileManager.default.removeItem(atPath: "/tmp/pockterm-mosh-\(f)") }
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        attach(app, name: "mosh-1-connected")
        typeIntoTerminal(app, "ps -o comm= -p $PPID > /tmp/pockterm-mosh-parent; echo typed-$((6*7)) > /tmp/pockterm-mosh-typed\n")
        let deadline = Date().addingTimeInterval(20)
        var parent = ""
        while Date() < deadline {
            parent = (try? String(contentsOfFile: "/tmp/pockterm-mosh-parent", encoding: .utf8)) ?? ""
            if !parent.isEmpty { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let typed = (try? String(contentsOfFile: "/tmp/pockterm-mosh-typed", encoding: .utf8)) ?? ""
        print("MOSH>>> parent=\(parent.trimmingCharacters(in: .whitespacesAndNewlines)) typed=\(typed.trimmingCharacters(in: .whitespacesAndNewlines))")
        XCTAssertTrue(parent.contains("mosh-server"), "shell isn't under mosh-server: \(parent)")
        XCTAssertEqual(typed.trimmingCharacters(in: .whitespacesAndNewlines), "typed-42")
        // The server was started with the host's idle timeout (96 h default).
        typeIntoTerminal(app, "echo $MOSH_SERVER_NETWORK_TMOUT > /tmp/pockterm-mosh-tmout; ps -o args= -p $PPID > /tmp/pockterm-mosh-args\n")
        Thread.sleep(forTimeInterval: 3)
        let tmout = (try? String(contentsOfFile: "/tmp/pockterm-mosh-tmout", encoding: .utf8)) ?? ""
        print("MOSH>>> tmout=\(tmout.trimmingCharacters(in: .whitespacesAndNewlines))")
        // Proof the screen comes back over mosh: the screenshot shows
        // SCREEN-56 (SwiftTerm's text isn't in the accessibility tree).
        typeIntoTerminal(app, "clear; echo SCREEN-$((7*8))\n")
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "mosh-2-echo")

        // Ending 1: the shell exits, the server says so.
        typeIntoTerminal(app, "exit\n")
        XCTAssertTrue(app.staticTexts["Session Closed"].waitForExistence(timeout: 15), app.debugDescription)
        attach(app, name: "mosh-3-closed")
        app.buttons["Close Session"].firstMatch.tap()

        // Ending 2: the user closes a live session; the app must tell the
        // server, or mosh-server stays running on the host. The host checks
        // `pgrep mosh-server` after this test.
        try connectToMac(app)
        typeIntoTerminal(app, "echo second > /tmp/pockterm-mosh-typed\n")
        Thread.sleep(forTimeInterval: 3)
        let second = (try? String(contentsOfFile: "/tmp/pockterm-mosh-typed", encoding: .utf8)) ?? ""
        XCTAssertEqual(second.trimmingCharacters(in: .whitespacesAndNewlines), "second")
        app.buttons["Close Session"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 5)
        print("MOSH>>> closed by the user")
    }

    /// Opens the host whose label is `label`, in portrait (the list is lazy, so
    /// a row can be missing in landscape), then turns to landscape.
    private func connectThenLandscape(_ app: XCUIApplication, label: String) {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        app.openTab("Connections")
        let host = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " \(label), ")).firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 5), app.debugDescription)
        host.tap()
        Thread.sleep(forTimeInterval: 6)
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
    }

    /// Needs the `mac` host with Use Mosh on. The screen must keep changing
    /// while output streams in; it stood still when acks were put off (#65).
    func testMoshStreamKeepsDrawing() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        connectThenLandscape(app, label: "mac")
        try? FileManager.default.removeItem(atPath: "/tmp/pockterm-mosh-parent")
        typeIntoTerminal(app, "clear; ps -o comm= -p $PPID > /tmp/pockterm-mosh-parent\n")
        Thread.sleep(forTimeInterval: 2)
        let parent = (try? String(contentsOfFile: "/tmp/pockterm-mosh-parent", encoding: .utf8)) ?? ""
        XCTAssertTrue(parent.contains("mosh-server"), "shell isn't under mosh-server: \(parent)")
        typeIntoTerminal(app, "end=$((SECONDS+12)); i=0; while ((SECONDS<end)); do ((i++)); printf '\\e[H'; for r in 1 2 3 4 5 6; do echo \"frame $((i*r)) $RANDOM$RANDOM\"; done; sleep 0.01; done\n")
        Thread.sleep(forTimeInterval: 3)
        var frames = Set<Data>()
        for _ in 0..<8 {
            frames.insert(app.screenshot().pngRepresentation)
            Thread.sleep(forTimeInterval: 0.4)
        }
        print("STREAM>>> distinct=\(frames.count) of 8")
        attach(app, name: "stream")
        app.buttons["Close Session"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 4)
        XCTAssertGreaterThanOrEqual(frames.count, 6, "the screen stood still while output streamed in")
    }

    /// Plain SSH, a full-screen program inside tmux, landscape to portrait,
    /// then Select All and Copy. Text past the new right edge must not come
    /// along. The host checks the clipboard (`simctl pbpaste`): nothing
    /// may follow the `>` that ends each SHOWN line. The host kills the `-L rot` tmux server after.
    func testCopyAfterRotationInTmux() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        connectThenLandscape(app, label: "pqmac")
        typeIntoTerminal(app, "tmux -L rot -f /dev/null new -A -s rot\n")
        Thread.sleep(forTimeInterval: 2)
        typeIntoTerminal(app, "for i in 1 2 3 4; do printf 'SHOWN%*sHIDDEN\\n' $((COLUMNS-12)) ''; done > /tmp/pockterm-rot; less -S /tmp/pockterm-rot\n")
        Thread.sleep(forTimeInterval: 2)
        attach(app, name: "landscape")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "portrait")
        let spot = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3))
        spot.press(forDuration: 1.2)
        let all = app.menuItems["Select All"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5), app.debugDescription)
        all.tap()
        let copy = app.menuItems["Copy"].firstMatch
        if !copy.waitForExistence(timeout: 3) { spot.press(forDuration: 1.2) }
        XCTAssertTrue(copy.waitForExistence(timeout: 5), app.debugDescription)
        copy.tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Close Session"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
    }

    /// The Mosh settings in the host editor, and the Mosh help page, in
    /// whatever language the app is launched in (-AppleLanguages via L_LANG).
    func testMoshSettingsAndHelp() throws {
        let app = XCUIApplication()
        if let lang = ProcessInfo.processInfo.environment["L_LANG"] {
            app.launchArguments += ["-AppleLanguages", "(\(lang))"]
        }
        app.launch()
        app.tabBars.buttons.element(boundBy: 0).tap()
        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost' OR label CONTAINS 'mac'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 5), app.debugDescription)
        let env = ProcessInfo.processInfo.environment
        // Trailing swipe actions sit on the left in right-to-left languages.
        ["ar", "he"].contains(env["L_LANG"] ?? "") ? hostRow.swipeRight() : hostRow.swipeLeft()
        app.buttons[env["L_EDIT"] ?? "Edit"].firstMatch.tap()
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        for _ in 0..<4 { form.swipeUp() }
        attach(app, name: "mosh-settings")
        print("MOSHUI>>> \(app.switches.allElementsBoundByIndex.map(\.label)) \(app.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty })")
        app.navigationBars.buttons.firstMatch.tap()

        app.navigationBars.buttons[env["L_HELP"] ?? "Help"].firstMatch.tap()
        let moshTopic = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mosh'")).firstMatch
        XCTAssertTrue(moshTopic.waitForExistence(timeout: 5), app.debugDescription)
        moshTopic.tap()
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "mosh-help-1")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        attach(app, name: "mosh-help-2")
        print("MOSHUI>>> links=\(app.links.allElementsBoundByIndex.map(\.label))")
    }

    /// tmux over the session (mosh or SSH, whichever the host uses), with
    /// the keyboard up, hidden, and up again. Each stage clears the screen
    /// and prints the pty size and tmux's window size, so a screenshot shows
    /// at once whether the status line is on screen and the sizes agree. The
    /// tmux server is `-L mt`, never the default socket.
    func testTmuxStatusLineWithKeyboard() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        typeIntoTerminal(app, "env -u TMUX tmux -L mt -f /dev/null new -A -s mt\n")
        Thread.sleep(forTimeInterval: 3)
        func stage(_ name: String) {
            typeIntoTerminal(app, "clear; echo STAGE-\(name) pty=$(stty size) win=$(tmux -L mt display -p '#{window_width}x#{window_height}'); seq 1 80\n")
            Thread.sleep(forTimeInterval: 3)
            attach(app, name: "tmuxkb-\(name)")
        }
        stage("1-keyboard-up")
        let hide = app.buttons["Hide Keyboard"]
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        hide.tap()
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "tmuxkb-2-keyboard-hidden")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "tmuxkb-3-keyboard-back")
        stage("4-after")
    }

    private func typeIntoTerminal(_ app: XCUIApplication, _ text: String) {
        if !app.keyboards.firstMatch.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no terminal keyboard")
        }
        app.typeText(text)
    }

    /// Prints a marker for the host and gives it time to screenshot the glasses.
    /// Issue #66: in glasses mode, typing on the phone stopped reaching the
    /// terminal once tmux was started. Run on a glasses simulator. The host
    /// checks /tmp/pockterm-g66-before and -after; kill the server afterwards
    /// with `tmux -L g66 kill-server`.
    func testGlassesTypingInsideTmux() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-glassesFontSize", "18"]
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard in glasses mode")
        app.typeText("echo BEFORE > /tmp/pockterm-g66-before\n")
        glassesCheckpoint("before-tmux")
        app.typeText("tmux -L g66 new -A -s g66\n")
        glassesCheckpoint("tmux-started")
        attach(app, name: "t1-after-tmux")
        print("G66_KEYBOARD_EXISTS>>>\(app.keyboards.firstMatch.exists)<<<")
        print("G66_SHOW_KEYBOARD>>>\(app.buttons["Show Keyboard"].exists)<<<")
        app.typeText("echo AFTER > /tmp/pockterm-g66-after\n")
        glassesCheckpoint("typed-in-tmux")
        attach(app, name: "t2-typed-in-tmux")
    }

    /// Issue #65: the phone as a trackpad in glasses mode. A raw-mode `cat`
    /// records the mouse bytes the clicks produce; then tmux with mouse on and
    /// two panes checks that a click moves focus to the pane under the pointer.
    func testGlassesTrackpad() throws {
        for f in ["events", "pane"] { try? FileManager.default.removeItem(atPath: "/tmp/pockterm-trackpad-\(f)") }
        let app = XCUIApplication()
        app.launchArguments += ["-glassesFontSize", "18"]
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("clear; printf '\\e[?1000h\\e[?1006h'; stty -icanon -echo min 1; cat > /tmp/pockterm-trackpad-events\n")
        app.buttons["Hide Keyboard"].firstMatch.tap()
        let pad = app.otherElements["glasses-trackpad"]
        XCTAssertTrue(pad.waitForExistence(timeout: 10), "no trackpad: \(app.debugDescription)")
        attach(app, name: "tp1-trackpad")
        pad.tap()                                                   // click in the middle
        Thread.sleep(forTimeInterval: 1)
        pad.twoFingerTap()                                          // the menu
        let inProgram = app.menuItems["Right-Click in Program"]
        XCTAssertTrue(inProgram.waitForExistence(timeout: 5), "no Right-Click in Program: \(app.debugDescription)")
        inProgram.tap()
        Thread.sleep(forTimeInterval: 1)
        let mid = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mid.press(forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["glasses-trackpad-click"].tap()                 // click further left
        Thread.sleep(forTimeInterval: 1)
        mid.press(forDuration: 0.8, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        glassesCheckpoint("trackpad-clicked")
        let events = (try? String(contentsOfFile: "/tmp/pockterm-trackpad-events", encoding: .utf8)) ?? ""
        print("TRACKPAD_EVENTS>>>\(events.replacingOccurrences(of: "\u{1B}", with: "ESC"))<<<")
        let presses = events.components(separatedBy: "\u{1B}[<").filter { $0.hasSuffix("M") }
        let releases = events.components(separatedBy: "\u{1B}[<").filter { $0.hasSuffix("m") }
        XCTAssertEqual(presses.count, 4, "tap, Right-Click in Program, Click button, hold-and-drag: \(events)")
        XCTAssertEqual(releases.count, 4, events)
        XCTAssertEqual(presses.map { $0.split(separator: ";")[0] }, ["0", "2", "0", "0"], events)
        // The drag moved the pointer left before the button click.
        let col = { (s: String) in Int(s.split(separator: ";")[1]) ?? 0 }
        XCTAssertLessThan(col(presses[2]), col(presses[0]), events)
        app.buttons["Close Session"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)

        // tmux with mouse on: a click on the right pane selects it.
        try connectToMac(app)
        app.typeText("tmux -L tp -f /dev/null new -s tp \\; set -g mouse on \\; split-window -h \\; select-pane -L\n")
        glassesCheckpoint("tmux-split")
        app.buttons["Hide Keyboard"].firstMatch.tap()
        XCTAssertTrue(pad.waitForExistence(timeout: 10), app.debugDescription)
        pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)),
                   withVelocity: .fast, thenHoldForDuration: 0.1)
        pad.tap()
        glassesCheckpoint("tmux-right-pane-clicked")
        app.buttons["Show Keyboard"].firstMatch.tap()
        app.typeText("tmux -L tp display -p '#{pane_index}' > /tmp/pockterm-trackpad-pane\n")
        Thread.sleep(forTimeInterval: 2)
        let pane = (try? String(contentsOfFile: "/tmp/pockterm-trackpad-pane", encoding: .utf8)) ?? ""
        XCTAssertEqual(pane.trimmingCharacters(in: .whitespacesAndNewlines), "1", "the click didn't select the right pane")
        attach(app, name: "tp2-tmux")
    }

    /// Glasses mode: leave the app with tmux running and come back. On
    /// device the glasses showed a portrait-shaped screen briefly, then went
    /// blank. Host screenshots the glasses at each checkpoint.
    func testGlassesBackgroundAndReturn() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-glassesFontSize", "18"]
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("tmux -L bk -f /dev/null new -A -s bk\n")
        app.typeText("seq 1 200\n")
        glassesCheckpoint("bk-1-before")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 6)
        glassesCheckpoint("bk-2-home")
        // The host may drop this session's connection here (hook-bk-2-home).
        Thread.sleep(forTimeInterval: 10)
        app.activate()
        Thread.sleep(forTimeInterval: 1)
        glassesCheckpoint("bk-3-back")
        Thread.sleep(forTimeInterval: 8)
        glassesCheckpoint("bk-4-settled")
        attach(app, name: "bk-phone")
    }

    /// Glasses mode: the display goes away and comes straight back (what
    /// returning from the background does on a device). The host replugs it
    /// quickly at each checkpoint; the terminal must still be on the glasses.
    func testGlassesQuickReplug() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-glassesFontSize", "18"]
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("seq 1 200\n")
        app.buttons["Hide Keyboard"].firstMatch.tap()
        for gap in ["qr-a", "qr-b", "qr-c", "qr-d"] {
            glassesCheckpoint(gap)
            Thread.sleep(forTimeInterval: 15)
        }
        glassesCheckpoint("qr-end")
    }

    /// Trackpad menu and tap-then-drag: Select All then Copy, tap-then-drag
    /// makes a selection (Copy appears), and Paste sends the clipboard to the
    /// shell, which a waiting `read` writes to /tmp/pockterm-trackpad-paste.
    func testGlassesTrackpadMenu() throws {
        try? FileManager.default.removeItem(atPath: "/tmp/pockterm-trackpad-paste")
        let app = XCUIApplication()
        app.launchArguments += ["-glassesFontSize", "18", "-trackpadTapDragWindow", "4"]
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        app.typeText("clear; seq 1 600 | paste -d' ' - - - - - - - - - -; read -r L; echo \"$L\" > /tmp/pockterm-trackpad-paste\n")
        app.buttons["Hide Keyboard"].firstMatch.tap()
        let pad = app.otherElements["glasses-trackpad"]
        XCTAssertTrue(pad.waitForExistence(timeout: 10), app.debugDescription)

        pad.twoFingerTap()
        XCTAssertTrue(app.menuItems["Select All"].waitForExistence(timeout: 5), "no menu: \(app.debugDescription)")
        attach(app, name: "m1-menu-no-selection")
        XCTAssertFalse(app.menuItems["Copy"].exists, "Copy offered with nothing selected")
        app.menuItems["Select All"].tap()
        glassesCheckpoint("m-select-all")
        pad.twoFingerTap()
        XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 5), app.debugDescription)
        app.menuItems["Copy"].tap()

        pad.tap()                                              // clears the selection
        pad.tap()
        let mid = pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mid.press(forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
        glassesCheckpoint("m-tap-drag")
        app.buttons["glasses-trackpad-right-click"].tap()
        XCTAssertTrue(app.menuItems["Copy"].waitForExistence(timeout: 5), "tap-then-drag selected nothing")
        attach(app, name: "m2-menu-after-drag")
        XCTAssertTrue(app.menuItems["Paste"].exists, app.debugDescription)
        app.menuItems["Paste"].tap()
        Thread.sleep(forTimeInterval: 3)
        attach(app, name: "m3-after-paste")
        glassesCheckpoint("m-pasted")
        let pasted = (try? String(contentsOfFile: "/tmp/pockterm-trackpad-paste", encoding: .utf8)) ?? ""
        print("TRACKPAD_PASTE>>>\(pasted)<<<")
        XCTAssertTrue(pasted.contains("1 2 3 4 5"), "paste didn't reach the shell: \(pasted)")
    }

    /// Issue #66: the mosh server goes silent (the host stops it with
    /// `kill -STOP` once /tmp/pockterm-mosh-ppid appears, and resumes it 12 s
    /// later). The client has to open a fresh socket and carry on: typing
    /// after the silence reaches the shell and the screen shows its output.
    func testMoshSurvivesASilentServer() throws {
        for f in ["ppid", "after"] { try? FileManager.default.removeItem(atPath: "/tmp/pockterm-mosh-\(f)") }
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        typeIntoTerminal(app, "echo $PPID > /tmp/pockterm-mosh-ppid\n")
        Thread.sleep(forTimeInterval: 25)
        typeIntoTerminal(app, "clear; echo AFTER-SILENCE-$((6*9)); echo after > /tmp/pockterm-mosh-after\n")
        Thread.sleep(forTimeInterval: 4)
        attach(app, name: "silence-1-after")
        let after = (try? String(contentsOfFile: "/tmp/pockterm-mosh-after", encoding: .utf8)) ?? ""
        XCTAssertEqual(after.trimmingCharacters(in: .whitespacesAndNewlines), "after")
        app.buttons["Close Session"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 5)
    }

    private func glassesCheckpoint(_ name: String) {
        print("GLASSES_CHECKPOINT \(name)")
        Thread.sleep(forTimeInterval: 4)
    }

    /// Glasses mode: closing a second session whose shell has exited. This
    /// hung the app (KeyboardProxyHost reloaded input views inside SwiftUI's
    /// update, and the keyboard animation re-entered it). Run on the glasses
    /// simulator.
    func testGlassesCloseExitedSession() throws {
        let app = XCUIApplication()
        app.launch()
        try connectToMac(app)
        XCTAssertTrue(app.buttons["Text Size on Glasses"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["New Session"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
        Thread.sleep(forTimeInterval: 4)
        app.typeText("exit\n")
        XCTAssertTrue(app.staticTexts["Session Closed"].waitForExistence(timeout: 10), "no Session Closed")
        app.buttons["Close Session"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Minimize"].waitForExistence(timeout: 60), "app stopped responding after the close")
        XCTAssertEqual(app.staticTexts.matching(identifier: "session-tab").count, 0, "both sessions still open")
        attach(app, name: "c1-after-close")
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
