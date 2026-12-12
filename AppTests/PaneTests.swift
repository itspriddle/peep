import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Rex panes (M8): Peep.app shows a document for `peep rex view` in a window laid over the pane,
/// over the pane protocol.
@MainActor
@Suite("Rex panes", .serialized, .timeLimit(.minutes(2)))
struct PaneTests {
    static let grid = PaneGrid(columns: 50, rows: 20, cellWidth: 16, cellHeight: 33)
    static let palette = TerminalPalette(foreground: ThemeColor(0xE0_E0_E0), background: ThemeColor(0x10_20_30))
    static let block = "block:01a26768-c7ad-7e86-b8cd-39949f6cd895"
    static let session = "session:01a25de3-9cf4-741e-a7f2-e4c0eba7700c"
    static let opener = "block:01a2682a-a8a2-7680-bc44-c811d12b083a"

    /// A long document with a link to another file, an in-page link, and a heading far down.
    static func makeFiles() throws -> (main: URL, other: URL) {
        var lines = ["# Main", "", "[Other](other.md) and [down](#far-away)", ""]
        for index in 1...120 {
            lines.append("Paragraph \(index) with enough words to wrap once or twice in a narrow pane.")
            lines.append("")
        }
        lines.append("## Far away")
        lines.append("")
        lines.append("The end.")
        let main = try MarkdownDocumentTests.temporaryFile(lines.joined(separator: "\n"), name: "main.md")
        let other = main.deletingLastPathComponent().appending(path: "other.md")
        try Data("# Other\n\nBack to [main](main.md).\n".utf8).write(to: other)
        return (main, other)
    }

    /// A session whose messages are recorded.
    final class Recorder {
        var messages: [PaneMessage] = []
        var disconnected = false

        var states: [PaneState] {
            messages.compactMap {
                if case .state(let state) = $0 { state } else { nil }
            }
        }

        var overlays: [PaneOverlay] {
            messages.compactMap {
                if case .overlay(let overlay) = $0 { overlay } else { nil }
            }
        }

        var statuses: [String?] {
            messages.compactMap {
                if case .status(let status) = $0 { status } else { nil }
            }
        }
    }

    /// Records what the session asks of placement, and lets a test place the pane.
    final class FakePanePlacing: PanePlacing {
        var followed: [(pane: RexPaneID, grid: PaneGrid)] = []
        var updates: [(pane: RexPaneID, grid: PaneGrid)] = []
        var stopped: [RexPaneID] = []
        var overlayWindows: [RexPaneID: Int] = [:]
        private var handlers: [RexPaneID: @MainActor (PanePlacementState) -> Void] = [:]

        func follow(_ pane: RexPaneID, grid: PaneGrid, onChange: @escaping @MainActor (PanePlacementState) -> Void) {
            followed.append((pane, grid))
            handlers[pane] = onChange
        }

        func update(_ pane: RexPaneID, grid: PaneGrid) {
            updates.append((pane, grid))
        }

        func stopFollowing(_ pane: RexPaneID) {
            stopped.append(pane)
            handlers[pane] = nil
        }

        func setOverlayWindow(_ number: Int, for pane: RexPaneID) {
            overlayWindows[pane] = number
        }

        var focused: [RexPaneID] = []

        func focus(_ pane: RexPaneID) {
            focused.append(pane)
        }

        /// Places the pane, or (nil) hides it with no reason.
        func place(_ pane: RexPaneID, _ placement: PanePlacement?) {
            report(pane, placement.map(PanePlacementState.placed) ?? .hidden(nil))
        }

        func report(_ pane: RexPaneID, _ state: PanePlacementState) {
            handlers[pane]?(state)
        }
    }

    static func makeSession(_ recorder: Recorder, placing: any PanePlacing = NoPanePlacing()) -> PaneSession {
        PaneSession(
            placing: placing, send: { recorder.messages.append($0) }, disconnect: { recorder.disconnected = true })
    }

    static func open(_ file: URL, in session: PaneSession, theme: PaneTheme? = nil) {
        session.handle(
            .open(
                PaneOpen(
                    file: file.path(percentEncoded: false), rexBlock: block, rexSession: Self.session, grid: grid,
                    theme: theme ?? PaneTheme(palette: palette, isDark: true), opener: opener)))
    }

    /// Waits until `condition` holds, polling.
    static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<600 {
            if condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Timed out")
        throw CancellationError()
    }

    @Test("opens a file and sends its state once the page is shown")
    func opens() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.states.isEmpty }
        let state = try #require(recorder.states.first)
        #expect(state.title == "Main")
        #expect(state.file == files.main.path(percentEncoded: false))
        #expect(state.opener == Self.opener)
        #expect(session.renderer?.coordinator.hasLoadedPage == true)
        #expect(session.document?.fileURL == files.main)
        #expect(NSDocumentController.shared.document(for: files.main) == nil, "never registered")
        #expect(!recorder.disconnected)

        session.handle(.queryState)
        #expect(recorder.states.count == 2, "queryState answers at once")
    }

    @Test("follows the pane while it's open: its grid, resizes, and the end")
    func following() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let placing = FakePanePlacing()
        let session = Self.makeSession(recorder, placing: placing)
        Self.open(files.main, in: session)
        let pane = RexPaneID(block: Self.block, session: Self.session)
        #expect(placing.followed.map(\.pane) == [pane])
        #expect(placing.followed.first?.grid == Self.grid)
        #expect(placing.overlayWindows.values.first == session.renderer?.window.windowNumber)
        session.renderer?.window.onPointerDown?()
        #expect(placing.focused == [pane], "a click in the overlay focuses the pane")
        #expect(PaneOverlayPanel.isPointerDown(.leftMouseDown) && PaneOverlayPanel.isPointerDown(.rightMouseDown))
        #expect(!PaneOverlayPanel.isPointerDown(.scrollWheel) && !PaneOverlayPanel.isPointerDown(.leftMouseUp))

        let resized = PaneGrid(columns: 80, rows: 30, cellWidth: 16, cellHeight: 33)
        session.handle(.resize(resized))
        #expect(placing.updates.map(\.pane) == [pane])
        #expect(placing.updates.first?.grid == resized)

        try await Self.waitUntil { !recorder.states.isEmpty }
        let window = try #require(session.renderer?.window)
        session.end()
        #expect(placing.stopped == [pane])
        #expect(session.document == nil)
        #expect(!window.isVisible)
        session.handle(.command(.zoomIn))
        #expect(session.pendingSteps == nil, "an ended pane does nothing")
    }

    @Test("a placement moves the window over the pane; none hides it; overlay is sent on changes only")
    func placement() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let placing = FakePanePlacing()
        let session = Self.makeSession(recorder, placing: placing)
        defer { session.end() }
        Self.open(files.main, in: session)
        let pane = RexPaneID(block: Self.block, session: Self.session)
        let window = try #require(session.renderer?.window)
        #expect(!window.isVisible, "hidden until placed")

        let frame = NSRect(x: 100, y: 120, width: 400, height: 300)
        placing.place(pane, PanePlacement(frame: frame, rexWindowNumber: 0))
        #expect(window.frame == frame)
        #expect(window.isVisible)
        #expect(recorder.overlays == [PaneOverlay(isShown: true)])

        let moved = NSRect(x: 140, y: 120, width: 360, height: 300)
        placing.place(pane, PanePlacement(frame: moved, rexWindowNumber: 0))
        #expect(window.frame == moved)
        #expect(recorder.overlays.count == 1, "still shown: nothing sent")

        placing.place(pane, nil)
        #expect(!window.isVisible)
        #expect(recorder.overlays == [PaneOverlay(isShown: true), PaneOverlay(isShown: false)])
        placing.place(pane, nil)
        #expect(recorder.overlays.count == 2)
    }

    @Test("an in-page link scrolls; a link to another file opens it, with back and forward")
    func links() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.states.isEmpty }
        let coordinator = try #require(session.renderer?.coordinator)
        let pageURL = try #require(coordinator.webView.url)

        session.follow(URL(string: "#far-away", relativeTo: pageURL)?.absoluteURL ?? pageURL)
        await session.pendingSteps?.value
        #expect(session.file == files.main)
        #expect(!recorder.statuses.contains { $0?.hasPrefix("No section") == true }, "\(recorder.statuses)")

        let other = try #require(URL(string: "other.md", relativeTo: pageURL)?.absoluteURL)
        session.follow(other)
        try await Self.waitUntil { recorder.states.last?.title == "Other" }
        #expect(session.file?.resolvingSymlinksInPath() == files.other.resolvingSymlinksInPath())
        #expect(session.history.count == 2)

        session.handle(.command(.back))
        try await Self.waitUntil { recorder.states.last?.title == "Main" }
        #expect(session.file == files.main)
        session.handle(.command(.forward))
        try await Self.waitUntil { recorder.states.last?.title == "Other" }
        #expect(session.file?.resolvingSymlinksInPath() == files.other.resolvingSymlinksInPath())
    }

    @Test("a live reload shows the page again")
    func liveReload() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.states.isEmpty }
        let text = try String(contentsOf: files.main, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "# Main", with: "# Main again").utf8).write(to: files.main)
        try await Self.waitUntil { recorder.states.last?.title == "Main again" }
    }

    @Test("theme and zoom change the page; find reports its matches")
    func relayout() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.states.isEmpty }

        session.handle(.theme(PaneTheme(themeID: "github", isDark: false)))
        await session.pendingSteps?.value
        #expect(session.renderer?.theme.id == "github")
        #expect(session.renderer?.isDark == false)

        session.handle(.command(.zoomIn))
        await session.pendingSteps?.value
        #expect(session.renderer?.zoom == PageZoom.larger(than: 1))

        session.handle(.command(.find("Paragraph 100")))
        try await Self.waitUntil { recorder.statuses.contains("1 of 1") }
        session.handle(.command(.endFind))
        try await Self.waitUntil { recorder.statuses.last == .some(nil) }
    }

    @Test("an unreadable file is a failure the client shows")
    func missingFile() async throws {
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(URL(filePath: "/nonexistent/\(UUID().uuidString).md"), in: session)
        guard case .failure = recorder.messages.first else {
            Issue.record("Expected a failure, got \(recorder.messages)")
            return
        }
    }
}
