import Foundation
import PeepCore

extension PaneViewer {
    /// The whole screen: blank, with a line saying what's happening while the app's window
    /// doesn't cover the pane, and the status line.
    func screen() -> String {
        var text = TerminalModes.beginUpdate + "\u{1B}[0m\u{1B}[2J"
        if !overlay.isShown {
            let message = overlay.reason ?? (state == nil ? "Opening \(fileName)…" : "Showing \(fileName)…")
            let line = String(TerminalText.printable(message).prefix(max(geometry.columns - 2, 0)))
            text += "\u{1B}[2;3H\u{1B}[2m\(line)\u{1B}[0m"
        }
        return text + statusLine() + TerminalModes.endUpdate
    }

    private var fileName: String {
        URL(filePath: state?.file ?? file).lastPathComponent
    }

    /// The last row: find input, help, a status message, or the title, in reverse video, cut to
    /// the pane's width.
    func statusLine() -> String {
        let text: String
        if let findInput {
            text = "/" + findInput
        } else if showsHelp {
            text = Self.help
        } else if let statusMessage {
            text = statusMessage
        } else {
            text = titleLine
        }
        let line = String(TerminalText.printable(text).prefix(geometry.columns))
        let padding = String(repeating: " ", count: max(geometry.columns - line.count, 0))
        return "\u{1B}[\(geometry.rows);1H\u{1B}[0;7m\(line)\(padding)\u{1B}[0m"
    }

    var titleLine: String {
        guard let state else {
            return " Opening…"
        }
        return " " + (state.title.isEmpty ? URL(filePath: state.file).lastPathComponent : state.title)
    }

    static let help =
        "j/k scroll  d/u half page  space/b page  g/G top/end  / find  n/N next  "
        + "H/L back/forward  +/-/0 zoom  c copy  o open in Peep  r colors  q quit"
}
