import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

@Suite("Pane viewer")
struct PaneViewerTests {
    /// Rex's pane from the spike: 39 rows of 33 px, 49 columns of 16 px.
    static let geometry = PaneViewer.Geometry(rows: 39, columns: 49, pixelWidth: 784, pixelHeight: 1287)
    static let pane = RexPaneID(
        block: "block:01a26768-c7ad-7e86-b8cd-39949f6cd895", session: "session:01a25de3-9cf4-741e-a7f2-e4c0eba7700c")
    static let opener = "block:01a2682a-a8a2-7680-bc44-c811d12b083a"

    private func viewer(theme: String? = nil) -> PaneViewer {
        PaneViewer(
            file: "/docs/README.md", pane: Self.pane, opener: Self.opener, themeID: theme, geometry: Self.geometry)
    }

    func replies(_ viewer: inout PaneViewer, _ text: String) -> PaneViewer.Output {
        var parser = TerminalInputParser()
        return viewer.receive(parser.read(Array(text.utf8)), pending: false, now: 1)
    }

    /// A viewer whose page the app has shown.
    func showing() -> (PaneViewer, PaneViewer.Output) {
        var viewer = viewer()
        _ = viewer.start(now: 0)
        _ = replies(&viewer, "\u{1B}]10;rgb:ff/ff/ff\u{1B}\\\u{1B}]11;rgb:00/00/00\u{1B}\\\u{1B}[?62c")
        let output = viewer.receive(
            .state(PaneState(file: "/docs/README.md", title: "Peep", openedAt: 0, opener: Self.opener)))
        return (viewer, output)
    }

    @Test("starts with the terminal modes and the color queries, then opens once the terminal answers")
    func opening() {
        var viewer = viewer()
        let start = viewer.start(now: 0)
        #expect(start.terminal.hasPrefix(TerminalModes.enter))
        #expect(start.terminal.contains(PaneViewer.queries))
        #expect(start.terminal.contains("Opening README.md…"))
        #expect(start.messages.isEmpty)
        let output = replies(
            &viewer,
            "\u{1B}]10;rgb:83/94/96\u{1B}\\\u{1B}]11;rgb:00/2b/36\u{1B}\\\u{1B}]4;4;rgb:26/8b/d2\u{1B}\\"
                + "\u{1B}[?997;1n\u{1B}[?62;22c")
        guard case .open(let open) = output.messages.first else {
            Issue.record("no open: \(output.messages)")
            return
        }
        #expect(open.file == "/docs/README.md")
        #expect(open.rexBlock == Self.pane.block)
        #expect(open.rexSession == Self.pane.session)
        #expect(open.opener == Self.opener)
        #expect(open.grid == PaneGrid(columns: 49, rows: 39, cellWidth: 16, cellHeight: 33))
        #expect(open.theme.palette?.background == ThemeColor(0x00_2B_36))
        #expect(open.theme.palette?.blue == ThemeColor(0x26_8B_D2))
        #expect(open.theme.isDark)
        #expect(viewer.phase == .opening)
    }

    @Test("opens anyway when the terminal doesn't answer, and sends --theme instead of colors")
    func silentTerminal() {
        var viewer = viewer(theme: "serif")
        _ = viewer.start(now: 0)
        var parser = TerminalInputParser()
        #expect(viewer.tick(now: 0.1, parser: &parser).messages.isEmpty)
        let output = viewer.tick(now: 1, parser: &parser)
        guard case .open(let open) = output.messages.first else {
            Issue.record("no open")
            return
        }
        #expect(open.theme == PaneTheme(themeID: "serif", palette: nil, isDark: true))
    }

    @Test("scrolling keys send scroll commands")
    func scrolling() {
        var (viewer, _) = showing()
        var parser = TerminalInputParser()
        func send(_ text: String) -> [PaneMessage] {
            viewer.receive(parser.read(Array(text.utf8)), pending: false, now: 2).messages
        }
        #expect(send("j") == [.command(.scroll(.lineDown))])
        #expect(send("\u{1B}[B") == [.command(.scroll(.lineDown))])
        #expect(send("k") == [.command(.scroll(.lineUp))])
        #expect(send("d") == [.command(.scroll(.halfPageDown))])
        #expect(send("u") == [.command(.scroll(.halfPageUp))])
        #expect(send(" ") == [.command(.scroll(.pageDown))])
        #expect(send("b") == [.command(.scroll(.pageUp))])
        #expect(send("\u{06}") == [.command(.scroll(.pageDown))], "Ctrl-F")
        #expect(send("f").isEmpty)
        #expect(send("g") == [.command(.scroll(.top))])
        #expect(send("G") == [.command(.scroll(.bottom))])
    }

    @Test("the screen says what's happening until the app's window covers the pane")
    func overlay() {
        var (viewer, _) = showing()
        let shown = viewer.receive(.overlay(PaneOverlay(isShown: true)))
        #expect(!shown.terminal.contains("README.md…"))
        #expect(shown.terminal.contains(" Peep"), "the status line shows the title")
        let hidden = viewer.receive(.overlay(PaneOverlay(isShown: false, reason: "Can't find the pane.")))
        #expect(hidden.terminal.contains("Can't find the pane."))
    }

    @Test("keys send commands; find is typed in the status line")
    func commands() {
        var (viewer, _) = showing()
        var parser = TerminalInputParser()
        func send(_ text: String) -> PaneViewer.Output {
            viewer.receive(parser.read(Array(text.utf8)), pending: false, now: 2)
        }
        #expect(send("+").messages == [.command(.zoomIn)])
        #expect(send("-").messages == [.command(.zoomOut)])
        #expect(send("0").messages == [.command(.zoomReset)])
        #expect(send("H").messages == [.command(.back)])
        #expect(send("L").messages == [.command(.forward)])
        #expect(send("o").messages == [.command(.popOut)])
        #expect(send("c").messages == [.command(.copy)])
        #expect(send("n").messages.isEmpty, "no find yet")
        let typing = send("/ne")
        #expect(typing.terminal.contains("/ne"))
        #expect(typing.messages.isEmpty)
        #expect(send("\u{7F}x\r").messages == [.command(.find("nx"))])
        #expect(send("n").messages == [.command(.findNext)])
        #expect(send("N").messages == [.command(.findPrevious)])
        #expect(viewer.receive(.status("2 of 5")).terminal.contains("2 of 5"))
        var escape = TerminalInputParser()
        #expect(
            viewer.receive(escape.read([0x1B]) + escape.flush(), pending: false, now: 3).messages == [
                .command(.endFind)
            ])
        #expect(send("q").quit == .normal)
        #expect(send("\u{1B}[99;5u").quit == .normal)
    }

    @Test("an appearance change and r ask for the colors again and send them as a theme")
    func requery() {
        var (viewer, _) = showing()
        let change = replies(&viewer, "\u{1B}[?997;2n")
        #expect(change.terminal.contains(PaneViewer.queries))
        let answer = replies(
            &viewer, "\u{1B}]10;rgb:00/00/00\u{1B}\\\u{1B}]11;rgb:ff/ff/ff\u{1B}\\\u{1B}[?997;2n\u{1B}[?62c")
        guard case .theme(let theme) = answer.messages.first else {
            Issue.record("no theme: \(answer.messages)")
            return
        }
        #expect(theme.palette?.background == ThemeColor(0xFF_FF_FF))
        #expect(!theme.isDark)
        var parser = TerminalInputParser()
        #expect(
            viewer.receive(parser.read(Array("r".utf8)), pending: false, now: 4).terminal.contains(PaneViewer.queries))
    }

    @Test("a resize redraws at once and tells the app the new grid after a pause")
    func resize() {
        var (viewer, _) = showing()
        let output = replies(&viewer, "\u{1B}[48;20;30;660;480t")
        #expect(output.terminal.contains("\u{1B}[2J"))
        #expect(output.messages.isEmpty)
        var parser = TerminalInputParser()
        let later = viewer.tick(now: 2, parser: &parser)
        #expect(later.messages == [.resize(PaneGrid(columns: 30, rows: 20, cellWidth: 16, cellHeight: 33))])
    }

    @Test("the status line strips control characters from titles and messages")
    func statusLine() {
        var (viewer, _) = showing()
        let output = viewer.receive(.status("evil\u{1B}]52;c;AAAA\u{07}\u{9B}2J"))
        #expect(!output.terminal.contains("\u{1B}]52"))
        #expect(!output.terminal.contains("\u{9B}"))
        #expect(TerminalText.printable("a\u{1B}b\u{85}c\u{2028}d") == "a b c d")
    }

    @Test("a failure before the first page quits with it; after, it's a status")
    func failures() {
        var opening = viewer()
        _ = opening.start(now: 0)
        #expect(opening.receive(.failure("The file couldn't be read.")).quit == .failure("The file couldn't be read."))
        var (viewer, _) = showing()
        let later = viewer.receive(.failure("Reload failed."))
        #expect(later.quit == nil)
        #expect(later.terminal.contains("Reload failed."))
    }
}
