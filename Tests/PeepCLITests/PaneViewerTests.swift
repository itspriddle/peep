import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

@Suite("Pane viewer")
struct PaneViewerTests: PaneViewerTesting {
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

    @Test("a resize redraws at once at the new size and tells the app the new grid after a pause")
    func resizeGrid() {
        var (viewer, _) = showing()
        let output = replies(&viewer, "\u{1B}[48;20;30;660;480t")
        #expect(output.terminal.contains("\u{1B}[2J"))
        #expect(output.terminal.contains("\u{1B}[20;1H\u{1B}[0;7m"), "the status line moves to the new last row")
        #expect(output.messages.isEmpty)
        var parser = TerminalInputParser()
        #expect(viewer.tick(now: 1.05, parser: &parser).messages.isEmpty, "not before the pause")
        let later = viewer.tick(now: 2, parser: &parser)
        #expect(later.messages == [.resize(PaneGrid(columns: 30, rows: 20, cellWidth: 16, cellHeight: 33))])
        #expect(viewer.tick(now: 3, parser: &parser).messages.isEmpty)
    }

    @Test("a drag's resizes become one, with the last grid; a size the app has already isn't sent")
    func resizeDebounce() {
        var (viewer, _) = showing()
        var parser = TerminalInputParser()
        viewer.resize(PaneViewer.Geometry(rows: 30, columns: 40, pixelWidth: 640, pixelHeight: 990), now: 1)
        viewer.resize(PaneViewer.Geometry(rows: 25, columns: 35, pixelWidth: 560, pixelHeight: 825), now: 1.05)
        #expect(viewer.tick(now: 1.1, parser: &parser).messages.isEmpty)
        #expect(
            viewer.tick(now: 1.2, parser: &parser).messages == [
                .resize(PaneGrid(columns: 35, rows: 25, cellWidth: 16, cellHeight: 33))
            ])
        viewer.resize(PaneViewer.Geometry(rows: 30, columns: 40, pixelWidth: 640, pixelHeight: 990), now: 2)
        viewer.resize(PaneViewer.Geometry(rows: 25, columns: 35, pixelWidth: 560, pixelHeight: 825), now: 2.01)
        #expect(viewer.tick(now: 3, parser: &parser).messages.isEmpty, "back where it was")
    }

    @Test("sizes without pixels (TIOCGWINSZ) keep the last cell size, else CSI 16t's, else 0")
    func cellFallback() {
        var (viewer, _) = showing()
        var parser = TerminalInputParser()
        viewer.resize(PaneViewer.Geometry(rows: 20, columns: 30, pixelWidth: 0, pixelHeight: 0), now: 1)
        #expect(
            viewer.tick(now: 2, parser: &parser).messages == [
                .resize(PaneGrid(columns: 30, rows: 20, cellWidth: 16, cellHeight: 33))
            ])

        let bare = PaneViewer.Geometry(rows: 24, columns: 80, pixelWidth: 0, pixelHeight: 0)
        var unknown = PaneViewer(file: "/a.md", pane: Self.pane, opener: nil, themeID: nil, geometry: bare)
        _ = unknown.start(now: 0)
        guard case .open(let open) = replies(&unknown, "\u{1B}[?62c").messages.first else {
            Issue.record("no open")
            return
        }
        #expect(open.grid == PaneGrid(columns: 80, rows: 24, cellWidth: 0, cellHeight: 0))

        var reported = PaneViewer(file: "/a.md", pane: Self.pane, opener: nil, themeID: nil, geometry: bare)
        _ = reported.start(now: 0)
        guard case .open(let open) = replies(&reported, "\u{1B}[6;34;17t\u{1B}[?62c").messages.first else {
            Issue.record("no open")
            return
        }
        #expect(open.grid == PaneGrid(columns: 80, rows: 24, cellWidth: 17, cellHeight: 34))
    }

    @Test("a pane too short for a page row is drawn but not sent, until it grows")
    func tinyPane() {
        var (viewer, _) = showing()
        var parser = TerminalInputParser()
        let tiny = replies(&viewer, "\u{1B}[48;1;30;33;480t")
        #expect(tiny.terminal.contains("\u{1B}[1;1H\u{1B}[0;7m"))
        #expect(viewer.tick(now: 2, parser: &parser).messages.isEmpty)
        _ = replies(&viewer, "\u{1B}[48;10;30;330;480t")
        #expect(
            viewer.tick(now: 3, parser: &parser).messages == [
                .resize(PaneGrid(columns: 30, rows: 10, cellWidth: 16, cellHeight: 33))
            ])
    }
}
