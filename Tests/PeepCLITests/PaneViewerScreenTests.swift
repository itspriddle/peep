import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

@Suite("Pane viewer screen")
struct PaneViewerScreenTests: PaneViewerTesting {
    @Test("help fits a narrow pane")
    func narrowHelp() {
        var viewer = PaneViewer(
            file: "/docs/README.md", pane: Self.pane, opener: nil, themeID: nil,
            geometry: PaneViewer.Geometry(rows: 10, columns: 20, pixelWidth: 0, pixelHeight: 0))
        _ = viewer.start(now: 0)
        _ = replies(&viewer, "\u{1B}[?62c")
        let output = type(&viewer, "?")
        #expect(statusText(output, row: 10).map(TerminalText.width(of:)) == 20)
    }

    @Test("the screen says what's happening on row 2, dim, until the app's window covers the pane")
    func screenText() {
        var opening = self.viewer()
        let start = opening.start(now: 0)
        #expect(start.terminal.contains("\u{1B}[2J"))
        #expect(start.terminal.contains("\u{1B}[2;3H\u{1B}[2mOpening README.md…\u{1B}[0m"))
        #expect(statusText(start)?.hasPrefix(" Opening README.md…") == true)

        var (viewer, first) = showing()
        #expect(first.terminal.contains("Peep's window for README.md is hidden."))
        let shown = viewer.receive(.overlay(PaneOverlay(isShown: true)))
        #expect(shown.terminal.contains("\u{1B}[2J"))
        #expect(!shown.terminal.contains("\u{1B}[2;3H"), "blank under the app's window")
        #expect(statusText(shown)?.hasPrefix(" Peep ") == true)
        #expect(viewer.receive(.overlay(PaneOverlay(isShown: true))).terminal.isEmpty, "no change, no redraw")
        let hidden = viewer.receive(
            .overlay(PaneOverlay(isShown: false, reason: "Switch to this pane's Rex window to see it.")))
        #expect(hidden.terminal.contains("\u{1B}[2;3H\u{1B}[2mSwitch to this pane's Rex window to see it."))
        let plain = viewer.receive(.overlay(PaneOverlay(isShown: false)))
        #expect(plain.terminal.contains("Peep's window for README.md is hidden."))
        let state = viewer.receive(
            .state(PaneState(file: "/docs/OTHER.md", title: "Other", openedAt: 0, opener: nil)))
        #expect(statusText(state)?.hasPrefix(" Other ") == true)
        #expect(!state.terminal.contains("\u{1B}[2J"), "a later page only redraws the status line")
    }

    @Test("a long reason wraps on the screen, without control characters")
    func screenWrap() {
        var viewer = PaneViewer(
            file: "/docs/README.md", pane: Self.pane, opener: nil, themeID: nil,
            geometry: PaneViewer.Geometry(rows: 6, columns: 24, pixelWidth: 0, pixelHeight: 0))
        _ = viewer.start(now: 0)
        let output = viewer.receive(
            .overlay(
                PaneOverlay(
                    isShown: false,
                    reason: "Peep can't find this pane in Rex's layout\u{1B}[31m, so its page isn't shown yet.")))
        #expect(output.terminal.contains("\u{1B}[2;3H\u{1B}[2mPeep can't find this"))
        #expect(output.terminal.contains("\u{1B}[3;3H"))
        #expect(!output.terminal.contains("\u{1B}[6;3H"), "never on the status line")
        #expect(!output.terminal.contains("\u{1B}[31m"))
        for line in TerminalText.wrap("a bb ccc dddddddddd e", columns: 4, limit: 10) {
            #expect(TerminalText.width(of: line) <= 4)
        }
        #expect(TerminalText.wrap("one two three four", columns: 9, limit: 1) == ["one two…"])
    }

    @Test("the status line shows the title and ? help, a status message until the next key, and fills the row")
    func statusMessages() {
        var (viewer, first) = showing()
        #expect(statusText(first) == " Peep" + String(repeating: " ", count: 49 - 5 - 7) + "? help ")
        let status = viewer.receive(.status("https://peep.now/"))
        #expect(statusText(status)?.hasPrefix(" https://peep.now/ ") == true)
        #expect(statusText(status)?.hasSuffix("? help ") == true)
        let cleared = type(&viewer, "j")
        #expect(cleared.messages == [.command(.scroll(.lineDown))])
        #expect(statusText(cleared)?.hasPrefix(" Peep ") == true)
        _ = viewer.receive(.status("Copied"))
        #expect(statusText(viewer.receive(.status(nil)))?.hasPrefix(" Peep ") == true)

        _ = type(&viewer, "/x\r")
        _ = viewer.receive(.status("1 of 3"))
        let next = type(&viewer, "n")
        #expect(viewer.statusMessage == "1 of 3", "n keeps the result until the app sends the next")
        #expect(!next.terminal.contains("\u{1B}[0;7m Peep"))
    }

    @Test("the status line strips control characters and cuts by display columns, wide characters as 2")
    func statusLine() {
        var (viewer, _) = showing()
        let output = viewer.receive(.status("evil\u{1B}]52;c;AAAA\u{07}\u{9B}2J\nline"))
        #expect(!output.terminal.contains("\u{1B}]52"))
        #expect(!output.terminal.contains("\u{9B}"))
        #expect(!output.terminal.contains("\n"))
        #expect(TerminalText.printable("a\u{1B}b\u{85}c\u{2028}d") == "a b c d")

        let wide = viewer.receive(.status(String(repeating: "漢字", count: 40)))
        #expect(statusText(wide).map(TerminalText.width(of:)) == 49)
        let emoji = viewer.receive(.status(String(repeating: "🙂x", count: 40)))
        #expect(statusText(emoji).map(TerminalText.width(of:)) == 49)
        let long = viewer.receive(
            .state(
                PaneState(file: "/docs/README.md", title: String(repeating: "t", count: 500), openedAt: 0, opener: nil))
        )
        #expect(statusText(long).map(TerminalText.width(of:)) == 49)
        #expect(statusText(long)?.hasSuffix(" ? help ") == true)

        #expect(TerminalText.width(of: "a漢🙂é") == 6)
        #expect(TerminalText.width(of: "❤️") == 2)
        #expect(TerminalText.prefix("漢字漢", columns: 5) == "漢字")
        #expect(TerminalText.suffix("ab漢字", columns: 5) == "b漢字")
    }

    @Test("a long find query shows its end")
    func longQuery() {
        var (viewer, _) = showing()
        let output = type(&viewer, "/" + String(repeating: "a", count: 60) + "END")
        let text = statusText(output) ?? ""
        #expect(text.hasSuffix("END "))
        #expect(TerminalText.width(of: text) == 49)
        #expect(output.terminal.hasSuffix("\u{1B}[39;49H\u{1B}[?25h"))
    }
}
