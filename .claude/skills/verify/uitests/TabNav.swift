import XCTest

/// Tab navigation that works on both idioms. iPhone has a bottom UITabBar;
/// iPad (iOS 26, sidebar-adaptable) has a floating top bar whose overflow
/// hides later tabs, plus a sidebar button that lists every tab.
extension XCUIApplication {
    func openTab(_ name: String) {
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
