#if targetEnvironment(macCatalyst)
import XCTest

/// Port forwarding on the Mac, in the sandbox: the app listens on a local port
/// (com.apple.security.network.server) and carries what connects to the
/// server. These are also the steps in the App Review notes.
final class MacForwardUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func fill(_ field: XCUIElement, _ text: String) {
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
    }

    /// What the other end says first, read by a program outside the app.
    private func banner(port: UInt16) -> String {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var limit = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return "connect: \(String(cString: strerror(errno)))" }
        var buffer = [UInt8](repeating: 0, count: 256)
        let n = recv(s, &buffer, buffer.count, 0)
        guard n > 0 else { return "recv: \(n) \(String(cString: strerror(errno)))" }
        return String(decoding: buffer[0..<n], as: UTF8.self)
    }

    func testLocalForwardListens() {
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        app.launchArguments = ["-demoData", "YES", "-steadyCaret", "YES"]
        app.launchEnvironment = ["DEMO_KEY": env["DEMO_KEY"] ?? "", "DEMO_USER": env["DEMO_USER"] ?? "",
                                 "DEMO_PORT": "2299", "DEMO_HOSTKEY": env["DEMO_HOSTKEY"] ?? ""]
        app.launch()
        app.activate()

        app.openTab("Forwarding")
        let add = app.buttons.matching(NSPredicate(format: "label ==[c] 'add'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), app.debugDescription)
        add.click()

        let label = app.textFields["Label"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), app.debugDescription)
        fill(label, "Review")
        attach(app, "editor")
        XCTAssertTrue(app.textFields["Bind Port"].firstMatch.exists, app.debugDescription)
        fill(app.textFields["Bind Port"].firstMatch, "8022")
        fill(app.textFields["Host"].firstMatch, "127.0.0.1")
        fill(app.textFields["Port"].firstMatch, "2299")

        let picker = app.descendants(matching: .any).matching(NSPredicate(format:
            "(elementType == \(XCUIElement.ElementType.popUpButton.rawValue) OR elementType == \(XCUIElement.ElementType.button.rawValue)) AND (label BEGINSWITH 'Host' OR value == 'None' OR label == 'None')")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 3), app.debugDescription)
        picker.click()
        let aurora = app.option("aurora")
        XCTAssertTrue(aurora.waitForExistence(timeout: 5), app.debugDescription)
        aurora.click()
        attach(app, "filled")
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 3) && save.isEnabled, app.debugDescription)
        save.click()

        let play = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'play'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5), app.debugDescription)
        play.click()
        let active = app.descendants(matching: .any).matching(NSPredicate(format:
            "label CONTAINS 'Active on :8022' OR value CONTAINS 'Active on :8022'")).firstMatch
        let listening = active.waitForExistence(timeout: 15)
        attach(app, "active")
        XCTAssertTrue(listening, app.debugDescription)

        let said = banner(port: 8022)
        XCTAssertTrue(said.hasPrefix("SSH-2.0"), said)
    }
}
#endif
