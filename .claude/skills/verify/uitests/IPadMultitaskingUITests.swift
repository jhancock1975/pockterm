#if !targetEnvironment(macCatalyst) // iPhone/iPad gestures and simulator hooks
import XCTest

/// Switches the iPad simulator's multitasking mode in the Settings app, for
/// testing glasses mode under iPadOS windowed apps / Stage Manager.
///   TEST_RUNNER_MULTITASKING=<label of the option to pick, or empty to dump>
final class IPadMultitaskingUITests: XCTestCase {
    func testSetMultitaskingMode() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.terminate()
        settings.launch()
        let item = settings.descendants(matching: .any).matching(NSPredicate(format:
            "label CONTAINS[c] 'Multitasking'")).firstMatch
        if !item.waitForExistence(timeout: 5) {
            let search = settings.searchFields.firstMatch
            if search.waitForExistence(timeout: 3) { search.tap(); search.typeText("Multitasking") }
        }
        XCTAssertTrue(item.waitForExistence(timeout: 8), settings.debugDescription)
        item.tap()
        sleep(2)
        let want = ProcessInfo.processInfo.environment["MULTITASKING"] ?? ""
        print("SETTINGS_TREE>>>\n\(settings.debugDescription)\n<<<SETTINGS_TREE")
        guard !want.isEmpty else { return }
        let option = settings.descendants(matching: .any).matching(NSPredicate(format:
            "label BEGINSWITH[c] %@", want)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), settings.debugDescription)
        option.tap()
        sleep(2)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "multitasking-\(want)"
        a.lifetime = .keepAlways
        add(a)
    }
}
#endif
