import Testing
import SwiftTerm
@testable import pockterm

private final class Sink: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
}

/// mosh draws a line longer than the screen by printing into the last
/// column and letting the terminal wrap the rest onto the next row.
@MainActor
@Test func linesStillWrapAfterTheScreenIsReset() {
    let sink = Sink()
    let terminal = Terminal(delegate: sink, options: TerminalOptions(cols: 10, rows: 4))
    terminal.feed(text: TerminalSession.resetScreenModes)
    terminal.feed(text: "\u{1B}[1;10HXabc")
    #expect(terminal.getLine(row: 0)?.translateToString(trimRight: true).hasSuffix("X") == true)
    #expect(terminal.getLine(row: 1)?.translateToString(trimRight: true) == "abc")
}
