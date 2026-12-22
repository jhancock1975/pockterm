#if !targetEnvironment(macCatalyst) // iPhone/iPad gestures and simulator hooks
import XCTest

/// The AI assistant is switched off for the China mainland App Store region.
/// scripts/test-china-ai runs this twice on one simulator: with the app's
/// storefrontOverride default set to CHN (TEST_RUNNER_EXPECT_AI=no), and
/// without it (=yes), so the switch is proven to hide every AI surface and
/// to hide nothing anywhere else. Needs the localhost host from
/// testPhase2KeyboardFix.
final class ChinaAIUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testAISurfaces() throws {
        let expectAI = ProcessInfo.processInfo.environment["EXPECT_AI"] == "yes"
        let app = XCUIApplication()
        app.launch()
        let started = Date()

        // 1. Settings: the AI Assistant row.
        app.openTab("Settings")
        let aiRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'AI Assistant'")).firstMatch
        let keyBarRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Key Bar'")).firstMatch
        XCTAssertTrue(keyBarRow.waitForExistence(timeout: 10), app.debugDescription)
        if expectAI {
            // A first launch hides it until StoreKit answers (or 5 s pass).
            XCTAssertTrue(aiRow.waitForExistence(timeout: 10), "AI settings row missing\n\(app.debugDescription)")
            print("AI_ROW_AFTER>>>\(Date().timeIntervalSince(started))<<<")
        } else {
            sleep(7)  // past the 5 s StoreKit timeout: it must stay hidden
            XCTAssertFalse(aiRow.exists, "AI settings row shown for CHN")
        }
        shot(app, "china-\(expectAI ? "on" : "off")-settings")

        // 2. Help → Your Data & Privacy: the assistant text.
        app.openTab("Connections")
        let help = app.buttons["Help"]
        XCTAssertTrue(help.waitForExistence(timeout: 10), "no Help button")
        help.tap()
        let privacy = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Your Data & Privacy'")).firstMatch
        // The last topic: below the fold of a lazy list.
        for _ in 0..<6 where !privacy.exists { app.swipeUp(); sleep(1) }
        XCTAssertTrue(privacy.waitForExistence(timeout: 5), app.debugDescription)
        privacy.tap()
        let noAccount = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'no account'")).firstMatch
        XCTAssertTrue(noAccount.waitForExistence(timeout: 5), app.debugDescription)
        let aiText = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS 'AI Assistant' OR label CONTAINS 'Anthropic' OR label CONTAINS 'Assistant conversations'"))
        XCTAssertEqual(aiText.count > 0, expectAI, "privacy help AI text\n\(app.debugDescription)")
        shot(app, "china-\(expectAI ? "on" : "off")-help")
        // Close the help sheet: drag it down from its top.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
        top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        sleep(1)

        // 3. The terminal's AI button.
        let hostRow = app.buttons.matching(NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 10), app.debugDescription)
        hostRow.tap()
        XCTAssertTrue(app.buttons["Minimize"].waitForExistence(timeout: 30), "terminal not up")
        sleep(2)
        XCTAssertEqual(app.buttons["AI Assistant"].exists, expectAI, "terminal AI button\n\(app.debugDescription)")
        shot(app, "china-\(expectAI ? "on" : "off")-terminal")
        app.buttons["Minimize"].tap()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
#endif
