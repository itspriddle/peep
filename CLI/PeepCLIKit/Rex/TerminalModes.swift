import Foundation

/// The terminal modes `peep rex view` turns on, and back off on exit (#133).
enum TerminalModes {
    /// Alternate screen, hidden cursor, no automatic wrap (so the status line's last cell can't
    /// scroll the screen), in-band resize reports (2048), appearance change reports (2031), and
    /// the kitty keyboard protocol's disambiguated keys (`CSI > 1 u`, pushed). No mouse modes:
    /// the mouse goes to the app's window over the pane.
    static let enter =
        "\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l\u{1B}[2J"
        + "\u{1B}[?2048h\u{1B}[?2031h\u{1B}[>1u"

    /// Undoes `enter`.
    static let exit =
        "\u{1B}[<u\u{1B}[?2031l\u{1B}[?2048l" + "\u{1B}[0m\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l"

    /// Synchronized update (mode 2026): the terminal shows a frame's changes at once.
    static let beginUpdate = "\u{1B}[?2026h"
    static let endUpdate = "\u{1B}[?2026l"
}
