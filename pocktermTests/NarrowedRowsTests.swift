import Testing
import SwiftTerm
@testable import pockterm

private final class Quiet: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
}

/// Three full rows on a 20-column screen, narrowed to 10. `prepare` picks the
/// screen that keeps no scrollback, the only kind left with hidden cells.
@MainActor private func narrowed(_ delegate: Quiet, _ prepare: (Terminal) -> Void) -> Terminal {
    let t = Terminal(delegate: delegate, options: TerminalOptions(cols: 20, rows: 5, scrollback: 100))
    prepare(t)
    t.feed(text: "\u{1B}[HaaaaaaaaaaHIDDENHIDD\r\nbbbbbbbbbbHIDDENHIDD\r\nccccccccccHIDDENHIDD")
    t.resize(cols: 10, rows: 5)
    t.trimRowsToWidth()
    return t
}

@MainActor @Test func copyAfterNarrowingUnderMoshHasOnlyWhatShows() {
    let d = Quiet()
    let t = narrowed(d) { $0.changeScrollback(nil) }
    #expect(t.getText(start: Position(col: 0, row: 0), end: Position(col: 10, row: 2))
            == "aaaaaaaaaa\nbbbbbbbbbb\ncccccccccc")
    #expect(!String(decoding: t.getBufferAsData(), as: UTF8.self).contains("HIDD"))
}

@MainActor @Test func copyAfterNarrowingInAFullScreenProgramHasOnlyWhatShows() {
    let d = Quiet()
    let t = narrowed(d) { $0.feed(text: "\u{1B}[?1049h") }     // tmux, vim, less
    #expect(t.isCurrentBufferAlternate)
    #expect(!t.getText(start: Position(col: 0, row: 0), end: Position(col: 10, row: 2)).contains("HIDD"))
    #expect(!String(decoding: t.getBufferAsData(), as: UTF8.self).contains("HIDD"))
}

/// With scrollback, narrowing rewraps the text instead; nothing may be lost.
@MainActor @Test func trimmingLeavesRewrappedTextAlone() {
    let d = Quiet()
    let t = Terminal(delegate: d, options: TerminalOptions(cols: 20, rows: 5, scrollback: 100))
    // Ends on an empty line: SwiftTerm never rewraps the cursor's own line.
    t.feed(text: String(repeating: "aaaaaaaaaaHIDDENHIDD\r\n", count: 3))
    t.resize(cols: 10, rows: 5)
    t.trimRowsToWidth()
    let text = String(decoding: t.getBufferAsData(), as: UTF8.self)
    #expect(text.components(separatedBy: "HIDDENHIDD").count == 4)
}

/// Half a wide character isn't left behind, and widening again works.
@MainActor @Test func trimmingThroughAWideCharacterDropsIt() {
    let d = Quiet()
    let t = Terminal(delegate: d, options: TerminalOptions(cols: 20, rows: 3, scrollback: 100))
    t.changeScrollback(nil)
    t.feed(text: "\u{1B}[H123456789漢字")                        // 漢 covers columns 9 and 10
    t.resize(cols: 10, rows: 3)
    t.trimRowsToWidth()
    #expect(t.getLine(row: 0)?.count == 10)
    #expect(t.getLine(row: 0)?.getTrimmedLength() == 9)
    t.resize(cols: 30, rows: 6)
    #expect(t.getLine(row: 0)?.count == 30)
}
