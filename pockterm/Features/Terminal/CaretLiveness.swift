import Foundation
import SwiftTerm

extension CursorStyle {
    /// The same caret shape with the blink taken off it.
    ///
    /// Shape is deliberately preserved: a server that asked for a bar caret
    /// through DECSCUSR should still get a bar when the session dies, just one
    /// that holds still.
    var steady: CursorStyle {
        switch self {
        case .blinkBlock, .steadyBlock: return .steadyBlock
        case .blinkUnderline, .steadyUnderline: return .steadyUnderline
        case .blinkBar, .steadyBar: return .steadyBar
        }
    }
}

extension TerminalSession.Status {
    /// Whether the far end can still take a keystroke.
    ///
    /// `connecting` counts: the caret belongs to a session that is on its way
    /// up, and stopping the blink for the second before the shell appears
    /// would only flicker.
    var acceptsInput: Bool {
        switch self {
        case .connecting, .connected: return true
        case .failed, .closed, .idleDisconnected, .reconnecting, .connectionLost: return false
        }
    }
}

/// UI tests set `steadyCaret` (`simctl spawn <udid> defaults write
/// John-Hancock.pockterm steadyCaret -bool YES`, or `-steadyCaret YES` as a
/// launch argument). A blinking caret is a UIKit animation that repeats
/// forever, so XCUITest never sees the app go idle and waits its full 60 s
/// before every step. Never set in normal use.
enum CaretBlink {
    static var disabled: Bool { UserDefaults.standard.bool(forKey: "steadyCaret") }

    static func style(_ requested: CursorStyle) -> CursorStyle {
        disabled ? requested.steady : requested
    }
}

/// The terminal view, with the caret held steady when `CaretBlink.disabled`,
/// including when the server asks for a blinking one (DECSCUSR).
final class PocktermTerminalView: TerminalView {
    override func cursorStyleChanged(source: Terminal, newStyle: CursorStyle) {
        super.cursorStyleChanged(source: source, newStyle: CaretBlink.style(newStyle))
    }
}
