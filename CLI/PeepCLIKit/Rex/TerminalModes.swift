import Foundation

/// The terminal modes `peep rex view` turns on, and back off on exit (#133).
enum TerminalModes {
    /// Alternate screen, hidden cursor, in-band resize reports (2048), appearance change
    /// reports (2031), and the kitty keyboard protocol's disambiguated keys (`CSI > 1 u`,
    /// pushed). No mouse modes: the mouse goes to the app's window over the pane.
    static let enter =
        "\u{1B}[?1049h\u{1B}[?25l\u{1B}[2J"
        + "\u{1B}[?2048h\u{1B}[?2031h\u{1B}[>1u"

    /// Undoes `enter`.
    static let exit =
        "\u{1B}[<u\u{1B}[?2031l\u{1B}[?2048l" + "\u{1B}[0m\u{1B}[?25h\u{1B}[?1049l"

    /// Synchronized update (mode 2026): the terminal shows a frame's changes at once.
    static let beginUpdate = "\u{1B}[?2026h"
    static let endUpdate = "\u{1B}[?2026l"
}

/// Text for the status line.
enum TerminalText {
    /// `text` without control characters (C0, DEL, C1) or line and paragraph separators, so a
    /// document title or link can't move the cursor or start an escape sequence.
    static func printable(_ text: String) -> String {
        String(
            String.UnicodeScalarView(
                text.unicodeScalars.map { scalar in
                    switch scalar.value {
                    case 0x00..<0x20, 0x7F...0x9F, 0x2028, 0x2029: " "
                    default: scalar
                    }
                }))
    }
}
