import Foundation
import PeepCore

@testable import PeepCLIKit

/// What the pane viewer suites share: Rex's pane from the spike, and ways to feed a viewer.
protocol PaneViewerTesting {}

extension PaneViewerTesting {
    /// 39 rows of 33 px, 49 columns of 16 px.
    static var geometry: PaneViewer.Geometry {
        PaneViewer.Geometry(rows: 39, columns: 49, pixelWidth: 784, pixelHeight: 1287)
    }
    static var pane: RexPaneID {
        RexPaneID(
            block: "block:01a26768-c7ad-7e86-b8cd-39949f6cd895",
            session: "session:01a25de3-9cf4-741e-a7f2-e4c0eba7700c")
    }
    static var opener: String { "block:01a2682a-a8a2-7680-bc44-c811d12b083a" }

    func viewer(theme: String? = nil) -> PaneViewer {
        PaneViewer(
            file: "/docs/README.md", pane: Self.pane, opener: Self.opener, themeID: theme, geometry: Self.geometry)
    }

    /// `text` from the terminal (a trailing lone `ESC` is the Escape key), at `now`.
    func type(_ viewer: inout PaneViewer, _ text: String, now: Double = 2) -> PaneViewer.Output {
        var parser = TerminalInputParser()
        var events = parser.read(Array(text.utf8))
        events += parser.flush()
        return viewer.receive(events, pending: false, now: now)
    }

    /// The terminal's replies, at 1 s.
    func replies(_ viewer: inout PaneViewer, _ text: String) -> PaneViewer.Output {
        var parser = TerminalInputParser()
        return viewer.receive(parser.read(Array(text.utf8)), pending: false, now: 1)
    }

    /// The status line's text in `output` (the last one drawn), without its escapes.
    func statusText(_ output: PaneViewer.Output, row: Int = 39) -> String? {
        guard let start = output.terminal.range(of: "\u{1B}[\(row);1H\u{1B}[0;7m", options: .backwards),
            let end = output.terminal.range(of: "\u{1B}[0m", range: start.upperBound..<output.terminal.endIndex)
        else {
            return nil
        }
        return String(output.terminal[start.upperBound..<end.lowerBound])
    }

    /// A viewer whose page the app has shown (its window not over the pane yet), and the output
    /// of the app's first `state`.
    func showing() -> (PaneViewer, PaneViewer.Output) {
        var viewer = viewer()
        _ = viewer.start(now: 0)
        _ = replies(&viewer, "\u{1B}]10;rgb:ff/ff/ff\u{1B}\\\u{1B}]11;rgb:00/00/00\u{1B}\\\u{1B}[?62c")
        let output = viewer.receive(
            .state(PaneState(file: "/docs/README.md", title: "Peep", openedAt: 0, opener: Self.opener)))
        return (viewer, output)
    }
}
