import Foundation
import PeepCore

extension PaneViewer {
    /// The whole screen, in the terminal's default colors: blank under the app's window, else a
    /// dim line on row 2 saying what's happening; and the status line.
    func screen() -> String {
        var text = TerminalModes.beginUpdate + "\u{1B}[0m\u{1B}[2J"
        if !overlay.isShown, geometry.rows >= 2 {
            let lines = TerminalText.wrap(
                TerminalText.printable(screenMessage), columns: max(geometry.columns - 4, 1),
                limit: max(geometry.rows - 3, 1))
            for (offset, line) in lines.enumerated() {
                text += "\u{1B}[\(offset + 2);3H\u{1B}[2m\(line)\u{1B}[0m"
            }
        }
        return text + statusLine() + TerminalModes.endUpdate
    }

    /// What the screen says while the app's window doesn't cover the pane.
    var screenMessage: String {
        if let reason = overlay.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            return reason
        }
        return state == nil ? "Opening \(fileName)…" : "Peep's window for \(fileName) is hidden."
    }

    private var fileName: String {
        URL(filePath: state?.file ?? file).lastPathComponent
    }

    /// The last row, in reverse video and cut to the pane's width: the find query being typed
    /// (with the cursor after it), help, or a status message or the title with `? help` at the
    /// right. Ends with the cursor shown at the query, or hidden.
    func statusLine() -> String {
        let columns = max(geometry.columns, 0)
        let row = max(geometry.rows, 1)
        var cursor: Int?
        var line: String
        if let findInput {
            line = TerminalText.suffix(TerminalText.printable("/" + findInput), columns: max(columns - 1, 0))
            cursor = TerminalText.width(of: line) + 1
        } else if showsHelp {
            let help = TerminalText.width(of: Self.help) <= columns ? Self.help : Self.shortHelp
            line = TerminalText.prefix(help, columns: columns)
        } else {
            let left = TerminalText.printable(statusMessage.map { " " + $0 } ?? titleLine)
            let hintWidth = TerminalText.width(of: Self.hint)
            if columns >= hintWidth + 12 {
                line = TerminalText.prefix(left, columns: columns - hintWidth - 1)
                let gap = columns - TerminalText.width(of: line) - hintWidth
                line += String(repeating: " ", count: max(gap, 0)) + Self.hint
            } else {
                line = TerminalText.prefix(left, columns: columns)
            }
        }
        let padding = String(repeating: " ", count: max(columns - TerminalText.width(of: line), 0))
        var text = "\u{1B}[\(row);1H\u{1B}[0;7m\(line)\(padding)\u{1B}[0m"
        if let cursor {
            text += "\u{1B}[\(row);\(min(cursor, max(columns, 1)))H\u{1B}[?25h"
        } else {
            text += "\u{1B}[?25l"
        }
        return text
    }

    var titleLine: String {
        guard let state else {
            return " Opening \(fileName)…"
        }
        let title = state.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return " " + (title.isEmpty ? URL(filePath: state.file).lastPathComponent : title)
    }

    static let hint = "? help "

    static let help =
        " j/k scroll  d/u half page  space/b page  g/G top/end  / find  n/N next/prev  "
        + "H/L back/forward  +/-/0 zoom  c copy  o open in Peep  r colors  q quit"

    /// `help` for narrow panes.
    static let shortHelp = " j/k d/u spc/b g/G scroll  / n N find  H/L history  +-0 zoom  c copy  o pop out  q quit"
}
