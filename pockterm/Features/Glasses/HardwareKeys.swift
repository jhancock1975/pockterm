import UIKit

/// Control and Meta combinations from a hardware keyboard, whatever input
/// source is active.
///
/// SwiftTerm builds Ctrl-C and Meta-x from the key's characters. Under an input
/// source whose keys aren't Latin (Zhuyin, Pinyin, Cangjie, Kana, Cyrillic...)
/// those are not "c" and "x", so Ctrl and Meta did nothing, or sent ESC and a
/// Bopomofo symbol. Then the physical key decides, read as US QWERTY. Latin
/// layouts (Dvorak, AZERTY) still go by their own characters.
enum HardwareKeys {
    /// The character a key produces on US QWERTY, or nil for keys that aren't
    /// letters, digits or punctuation.
    static func latinCharacter(forKeyCode code: Int, shifted: Bool) -> Character? {
        switch code {
        case 4...29:   // A...Z
            let scalar = UnicodeScalar(UInt8((shifted ? 65 : 97) + code - 4))
            return Character(scalar)
        case 30...38:  // 1...9
            return Character(String(shifted ? Array("!@#$%^&*(")[code - 30] : Array("123456789")[code - 30]))
        case 39: return shifted ? ")" : "0"
        case 44: return " "
        case 45: return shifted ? "_" : "-"
        case 46: return shifted ? "+" : "="
        case 47: return shifted ? "{" : "["
        case 48: return shifted ? "}" : "]"
        case 49: return shifted ? "|" : "\\"
        case 51: return shifted ? ":" : ";"
        case 52: return shifted ? "\"" : "'"
        case 53: return shifted ? "~" : "`"
        case 54: return shifted ? "<" : ","
        case 55: return shifted ? ">" : "."
        case 56: return shifted ? "?" : "/"
        default: return nil
        }
    }

    /// The control byte for `ch`, as xterm sends it.
    static func controlByte(_ ch: Character) -> UInt8? {
        switch ch {
        case "a"..."z": return ch.asciiValue! - 0x60
        case "A"..."Z": return ch.asciiValue! - 0x40
        case " ", "@", "2": return 0x00
        case "[": return 0x1b
        case "\\": return 0x1c
        case "]": return 0x1d
        case "^", "6": return 0x1e
        case "_", "-", "/": return 0x1f
        default: return nil
        }
    }

    /// The bytes for a Ctrl or Meta key press, or nil to leave the press to
    /// SwiftTerm: no Ctrl or Meta held, or the key already gives a Latin
    /// character, which SwiftTerm handles itself.
    static func bytes(characters: String, keyCode: Int, control: Bool, meta: Bool,
                      shift: Bool) -> [UInt8]? {
        guard control || meta else { return nil }
        if characters.unicodeScalars.allSatisfy({ $0.isASCII }) && !characters.isEmpty { return nil }
        guard let latin = latinCharacter(forKeyCode: keyCode, shifted: shift) else { return nil }
        if control {
            guard let byte = controlByte(latin) else { return nil }
            return meta ? [0x1b, byte] : [byte]
        }
        return [0x1b] + Array(String(latin).utf8)
    }
}
