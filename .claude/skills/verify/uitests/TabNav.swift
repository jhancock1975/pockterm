import XCTest

/// Tab navigation that works on both idioms. iPhone has a bottom UITabBar;
/// iPad (iOS 26, sidebar-adaptable) has a floating top bar whose overflow
/// hides later tabs, plus a sidebar button that lists every tab.
extension XCUIElement {
    /// A tap on iPhone and iPad, a real mouse click on Mac: Catalyst's
    /// synthesized taps do not reach sidebar rows or toolbar menus.
    func hit() {
        #if targetEnvironment(macCatalyst)
        click()
        #else
        tap()
        #endif
    }
}

extension XCUIApplication {
    /// A button, menu button or menu item by its label (or a menu item's
    /// title), so the same step finds an iPhone navigation-bar button and a
    /// Mac toolbar menu. Fails the test if none appears within 5 s.
    /// Opens a menu button and picks an item, clicking the button again if
    /// the menu did not open (on the Mac a click can go to activating the window).
    func pick(_ item: String, from menu: String, or other: String? = nil,
              file: StaticString = #filePath, line: UInt = #line) {
        let button = control(menu, or: other, file: file, line: line)
        let names = [item]
        let types = [XCUIElement.ElementType.button, .menuItem].map(\.rawValue)
        let entry = descendants(matching: .any).matching(NSPredicate(format:
            "(label IN %@ OR title IN %@) AND elementType IN %@", names, names, types)).firstMatch
        for _ in 0..<3 {
            button.hit()
            if entry.waitForExistence(timeout: 2), entry.isHittable { entry.hit(); return }
        }
        XCTFail("menu \(menu) has no \(item)\n\(debugDescription)", file: file, line: line)
    }

    /// An option in an open picker: a button on iPhone, a pop-up menu item on Mac.
    func option(_ name: String) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        menuItems.matching(NSPredicate(format: "title == %@ OR label == %@", name, name)).firstMatch
        #else
        buttons[name].firstMatch
        #endif
    }

    func control(_ name: String, or other: String? = nil,
                 file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let names = [name] + (other.map { [$0] } ?? [])
        let types = [XCUIElement.ElementType.button, .menuButton, .menuItem].map(\.rawValue)
        let found = descendants(matching: .any).matching(NSPredicate(format:
            "(label IN %@ OR title IN %@) AND elementType IN %@", names, names, types)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5), "no control \(names)\n\(debugDescription)",
                      file: file, line: line)
        return found
    }

    func openTab(_ name: String) {
        #if targetEnvironment(macCatalyst)
        // Mac: the sidebar is always showing, one row per tab.
        let row = cells.matching(NSPredicate(format: "label == %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "sidebar has no \(name)\n\(debugDescription)")
        activate()
        row.click()
        sleep(1)
        return
        #else
        let bar = tabBars.firstMatch
        if bar.exists, bar.buttons[name].exists {
            bar.buttons[name].tap(); return
        }
        // iPad top bar: tab items are buttons labelled with the tab title
        // (identifier is the SF Symbol name) while they fit; the rest go
        // behind a "Next Page" arrow.
        // A tab half under the "Next Page" arrow still reports hittable, and a
        // tap on its centre pages the bar instead: only tap it when it ends
        // left of the arrow (right of it in RTL), else use the sidebar.
        let direct = buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        // The arrow: a narrow, unidentified button in the top bar, away from
        // the navigation bar's own buttons at the screen edges.
        let arrow = buttons.allElementsBoundByIndex.first {
            $0.frame.minY < 80 && $0.frame.width < 40 && $0.identifier.isEmpty
                && $0.frame.minX > 200 && $0.frame.maxX < frame.width - 200
        }
        let clipped: Bool = {
            guard let arrow, direct.exists else { return false }
            let d = direct.frame, a = arrow.frame
            return d.maxX > a.minX && d.minX < a.maxX
        }()
        if direct.exists, direct.isHittable, !clipped { direct.tap(); return }
        // Otherwise open the sidebar and pick it there.
        let toggle = buttons.matching(identifier: "ToggleSideBar").firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 3),
                      "no tab bar or sidebar button for \(name)\n\(debugDescription)")
        toggle.tap()
        let item = descendants(matching: .any).matching(NSPredicate(format:
            "label == %@ AND (elementType == %d OR elementType == %d)",
            name, XCUIElement.ElementType.button.rawValue,
            XCUIElement.ElementType.cell.rawValue)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 3),
                      "sidebar has no \(name)\n\(debugDescription)")
        item.tap()
        sleep(1)
        // Collapse it again if it stayed open, so it does not cover what the
        // test does next.
        if item.exists, item.isHittable, toggle.exists, toggle.isHittable { toggle.tap() }
        #endif
    }
}

final class TabNavProbe: XCTestCase {
    func testDumpTree() {
        let app = XCUIApplication()
        app.launch()
        sleep(3)
        print("TREE>>>\n\(app.debugDescription)\n<<<TREE")
    }
}
