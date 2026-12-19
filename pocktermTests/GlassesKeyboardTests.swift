import Testing
import UIKit
@testable import pockterm

/// The keyboard drawn on the glasses: its layout is arithmetic, so what is
/// under a point can be settled without a display.
@Suite struct GlassesKeyboardTests {
    @Test func everyPrintableASCIICharacterIsAKeyOrShiftAndAKey() {
        var reachable = Set<Character>()
        for row in GlassesKeyboardLayout.rows {
            for key in row {
                if case .text(let normal, let shifted) = key.kind {
                    reachable.formUnion(normal)
                    reachable.formUnion(shifted)
                }
            }
        }
        let missing = (32...126).compactMap { Character(UnicodeScalar($0)!) }.filter { !reachable.contains($0) }
        #expect(missing.isEmpty, "unreachable: \(missing)")
    }

    @Test func hasTheControlKeys() {
        let ids = Set(GlassesKeyboardLayout.rows.flatMap { $0.map(\.id) })
        for id in ["esc", "tab", "ctrl", "meta", "shift", "return", "backspace", "space", "hide",
                   "left", "down", "up", "right", "phone"] {
            #expect(ids.contains(id), "no \(id) key")
        }
    }

    @Test func aKeyIsFoundAtItsOwnCenter() {
        for row in GlassesKeyboardLayout.rows {
            for key in row {
                let c = GlassesKeyboardLayout.center(of: key.id)
                #expect(c != nil)
                let found = c.flatMap { GlassesKeyboardLayout.key(atX: $0.x, y: $0.y) }
                #expect(found?.id == key.id, "\(key.id) found \(String(describing: found?.id))")
            }
        }
    }

    @Test func pointsOutsideTheKeyboardHitNothing() {
        #expect(GlassesKeyboardLayout.key(atX: -0.1, y: 0.5) == nil)
        #expect(GlassesKeyboardLayout.key(atX: 0.5, y: 1.1) == nil)
    }

    @Test func theKeyboardTakesFortyPercentOfTheGlasses() {
        #expect(GlassesKeyboardLayout.heightFraction == 0.4)
    }
}

@Suite(.serialized) struct GlassesKeyboardChoiceTests {
    @Test func defaultsFollowTheMode() {
        UserDefaults.standard.removeObject(forKey: GlassesKeyboardChoice.key)
        #expect(GlassesKeyboardChoice.preferred(inMouseMode: true) == .glasses)
        #expect(GlassesKeyboardChoice.preferred(inMouseMode: false) == .phone)
    }

    @Test func aPickWinsInBothModes() {
        defer { UserDefaults.standard.removeObject(forKey: GlassesKeyboardChoice.key) }
        UserDefaults.standard.set("phone", forKey: GlassesKeyboardChoice.key)
        #expect(GlassesKeyboardChoice.preferred(inMouseMode: true) == .phone)
        UserDefaults.standard.set("glasses", forKey: GlassesKeyboardChoice.key)
        #expect(GlassesKeyboardChoice.preferred(inMouseMode: false) == .glasses)
    }
}
