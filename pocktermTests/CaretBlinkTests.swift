import Foundation
import SwiftTerm
import Testing
@testable import pockterm

@Suite(.serialized) struct CaretBlinkTests {
    @Test func blinksUnlessTestsAskForASteadyCaret() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "steadyCaret")
        #expect(CaretBlink.style(.blinkBar) == .blinkBar)
        defaults.set(true, forKey: "steadyCaret")
        defer { defaults.removeObject(forKey: "steadyCaret") }
        #expect(CaretBlink.style(.blinkBar) == .steadyBar)
        #expect(CaretBlink.style(.blinkBlock) == .steadyBlock)
        #expect(CaretBlink.style(.steadyUnderline) == .steadyUnderline)
    }
}
