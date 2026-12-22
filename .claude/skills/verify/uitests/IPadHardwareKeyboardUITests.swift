#if !targetEnvironment(macCatalyst) // iPhone/iPad gestures and simulator hooks
import XCTest

/// iPad with a hardware keyboard: typed keys, Ctrl-C and arrow-key history
/// must reach the remote shell. Ground truth is files the shell writes on the
/// Mac, checked by the runner. Needs the "mac" localhost host.
///
/// Run with the simulator's hardware keyboard connected:
///   defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool true
final class IPadHardwareKeyboardUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testHardwareKeysReachTheShell() throws {
        let app = XCUIApplication()
        let quiescence = NSSelectorFromString("_setUsesQuiescenceWaiting:")
        if app.responds(to: quiescence) { app.perform(quiescence, with: nil) }
        app.launch()

        let hostRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'localhost'")).firstMatch
        XCTAssertTrue(hostRow.waitForExistence(timeout: 10), app.debugDescription)
        hostRow.tap()
        XCTAssertTrue(app.buttons["Minimize"].waitForExistence(timeout: 20), "terminal not up")
        sleep(3)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        sleep(1)

        // One typeText per command: every XCUITest action waits up to 60 s for
        // an idle app, the blinking caret means it never idles, and the
        // private switch that turned that wait off is gone in Xcode 27.
        func keys(_ s: String) { app.typeText(s) }
        keys("echo HWKB-OK > /tmp/pockterm-hwkb\r")
        sleep(1)
        keys("sleep 100\r")
        sleep(1)
        app.typeKey("c", modifierFlags: .control)
        sleep(1)
        keys("echo CTRLC-OK > /tmp/pockterm-ctrlc\r")
        sleep(1)
        keys("echo H >> /tmp/pockterm-hist\r")
        sleep(1)
        app.typeKey(.upArrow, modifierFlags: [])
        sleep(1)
        app.typeKey(.return, modifierFlags: [])
        sleep(2)
        print("SOFTWARE_KB_VISIBLE>>>\(app.keyboards.firstMatch.exists)<<<")
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "hwkb-terminal"
        a.lifetime = .keepAlways
        add(a)
    }
}
#endif
