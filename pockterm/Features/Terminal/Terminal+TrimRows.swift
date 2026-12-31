import SwiftTerm

extension Terminal {
    /// Cuts every row on screen to the terminal's width. Call after a resize.
    ///
    /// SwiftTerm does this itself only when the screen has scrollback. Without
    /// it (a mosh session, or tmux and vim on the alternate screen) a narrower
    /// terminal keeps the old cells past its right edge. They aren't drawn,
    /// but copying several lines, and the assistant, picked them up.
    func trimRowsToWidth() {
        // An empty cell. CharData.Null is a mutable static, which strict
        // concurrency won't read.
        let blank = BufferLine(cols: 1)[0]
        for row in 0..<rows {
            guard let line = getLine(row: row), line.count > cols else { continue }
            line.resize(cols: cols, fillData: blank)
            // A wide character cut in half has nowhere to put its other half.
            if line.getWidth(index: cols - 1) == 2 { line[cols - 1] = blank }
        }
    }
}
