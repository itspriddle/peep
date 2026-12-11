import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Rex panes (M8, #132): Peep.app renders a document for `peep rex view` as tiles in shared
/// memory, over the pane protocol.
@MainActor
@Suite("Rex panes", .serialized, .timeLimit(.minutes(2)))
struct PaneTests {
    static let size = PaneSize(pixelWidth: 800, pixelHeight: 600, scale: 2)
    static let palette = TerminalPalette(foreground: ThemeColor(0xE0_E0_E0), background: ThemeColor(0x10_20_30))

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

        var documents: [PaneDocument] {
            messages.compactMap {
                if case .document(let document) = $0 { document } else { nil }
            }
        }

        var tiles: [PaneTile] {
            messages.compactMap {
                if case .tile(let tile) = $0 { tile } else { nil }
            }
        }

        var statuses: [String?] {
            messages.compactMap {
                if case .status(let status) = $0 { status } else { nil }
            }
        }
    }

    static func makeSession(_ recorder: Recorder, tiles: PaneTileStore = PaneTileStore()) -> PaneSession {
        PaneSession(
            tiles: tiles, send: { recorder.messages.append($0) }, disconnect: { recorder.disconnected = true })
    }

    static func open(_ file: URL, in session: PaneSession, theme: PaneTheme? = nil) {
        session.handle(
            .open(
                PaneOpen(
                    file: file.path(percentEncoded: false), size: size,
                    theme: theme ?? PaneTheme(palette: palette, isDark: true), opener: "block:test")))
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

    @Test("opens a file and sends its page: generation, size, title, top")
    func opens() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.documents.isEmpty }
        let document = try #require(recorder.documents.first)
        #expect(document.generation == 1)
        #expect(document.pixelWidth == 800)
        #expect(document.pixelHeight > 3000, "a long page")
        #expect(document.title == "Main")
        #expect(document.top == 0)
        #expect(document.file == files.main.path(percentEncoded: false))
        #expect(session.document?.fileURL == files.main)
        #expect(NSDocumentController.shared.document(for: files.main) == nil, "never registered")
        #expect(!recorder.disconnected)
    }

    @Test("tiles are the pane's width in RGBA, drawn even far down the page, with their links")
    func tiles() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let store = PaneTileStore()
        let session = Self.makeSession(recorder, tiles: store)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.documents.isEmpty }
        let document = try #require(recorder.documents.first)
        let tile = PaneConversation.tileHeight
        let lastTop = (document.pixelHeight - 1) / tile * tile
        session.handle(.requestTiles(PaneTileRequest(generation: 1, top: 0, bottom: tile)))
        session.handle(.requestTiles(PaneTileRequest(generation: 1, top: lastTop, bottom: lastTop + tile)))
        session.handle(.requestTiles(PaneTileRequest(generation: 0, top: 0, bottom: tile)))  // stale
        try await Self.waitUntil { recorder.tiles.count == 2 }
        await session.pendingSteps?.value
        #expect(recorder.tiles.count == 2, "nothing for a stale generation")

        let first = try #require(recorder.tiles.first { $0.top == 0 })
        #expect(first.width == 800)
        #expect(first.height == tile)
        let last = try #require(recorder.tiles.first { $0.top == lastTop })
        #expect(last.height == document.pixelHeight - lastTop, "the last tile stops at the page's end")
        for drawn in [first, last] {
            #expect(store.names.contains(drawn.sharedMemoryName))
            let bytes = try #require(
                SharedMemory.read(name: drawn.sharedMemoryName, count: drawn.width * drawn.height * 4))
            #expect(Self.hasInk(bytes, background: Self.palette.background), "\(drawn.top) is drawn")
        }

        let urls = first.links.map(\.url)
        #expect(urls.contains { $0.hasPrefix("file://") && $0.hasSuffix("/other.md") }, "\(urls)")
        #expect(urls.contains { $0.hasSuffix("#far-away") })
        #expect(!urls.contains { $0.hasPrefix(DocumentURLScheme.name) }, "never a peep-doc URL")
        for link in first.links {
            #expect(link.width > 0 && link.height > 0)
            #expect(link.top < tile)
        }
        #expect(last.links.allSatisfy { $0.top + $0.height > lastTop }, "only the last tile's links")
        #expect(!last.links.contains { $0.url.hasSuffix("/other.md") })
    }

    @Test("clicking an in-page link moves the view; a link to another file opens it, with back and forward")
    func links() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.documents.isEmpty }
        session.handle(.requestTiles(PaneTileRequest(generation: 1, top: 0, bottom: PaneConversation.tileHeight)))
        try await Self.waitUntil { !recorder.tiles.isEmpty }
        let links = try #require(recorder.tiles.first).links
        let down = try #require(links.first { $0.url.hasSuffix("#far-away") })
        let other = try #require(links.first { $0.url.hasSuffix("/other.md") })

        session.handle(.click(PanePoint(generation: 1, left: down.left + 2, top: down.top + 2)))
        try await Self.waitUntil { recorder.documents.count == 2 }
        let scrolled = recorder.documents[1]
        #expect(scrolled.generation == 2)
        #expect(scrolled.top > 3000, "at the heading")

        session.handle(.click(PanePoint(generation: 1, left: other.left + 2, top: other.top + 2)))
        await session.pendingSteps?.value
        #expect(recorder.documents.count == 2, "a click on a stale generation does nothing")
        session.handle(.click(PanePoint(generation: 2, left: other.left + 2, top: other.top + 2)))
        try await Self.waitUntil { recorder.documents.last?.title == "Other" }
        #expect(recorder.documents.last?.top == 0)
        #expect(session.file?.resolvingSymlinksInPath() == files.other.resolvingSymlinksInPath())

        session.handle(.command(.back))
        try await Self.waitUntil { recorder.documents.last?.title == "Main" }
        #expect(recorder.documents.last?.top == scrolled.top, "back returns where the reader was")
        session.handle(.command(.forward))
        try await Self.waitUntil { recorder.documents.last?.title == "Other" }
    }

    @Test("a live reload sends a new generation and keeps the client's position")
    func liveReload() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.documents.isEmpty }
        session.handle(.command(.scrolled(top: 2000)))
        let text = try String(contentsOf: files.main, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "The end.", with: "The new end.").utf8).write(to: files.main)
        try await Self.waitUntil { recorder.documents.count >= 2 }
        let reloaded = try #require(recorder.documents.last)
        #expect(reloaded.generation > 1)
        #expect(abs(reloaded.top - 2000) < 120, "kept near \(reloaded.top)")
    }

    @Test("theme, resize, and zoom send new pages; find reports its matches")
    func relayout() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = Self.makeSession(recorder)
        defer { session.end() }
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.documents.isEmpty }
        let height = try #require(recorder.documents.first).pixelHeight

        session.handle(.theme(PaneTheme(themeID: "github", isDark: false)))
        try await Self.waitUntil { recorder.documents.count == 2 }
        #expect(session.renderer?.theme.id == "github")
        #expect(session.renderer?.isDark == false)

        session.handle(.resize(PaneSize(pixelWidth: 400, pixelHeight: 600, scale: 2)))
        try await Self.waitUntil { recorder.documents.count == 3 }
        #expect(recorder.documents[2].pixelWidth == 400)
        #expect(recorder.documents[2].pixelHeight > height, "a narrower page is taller")

        session.handle(.command(.zoomIn))
        try await Self.waitUntil { recorder.documents.count == 4 }
        #expect(session.renderer?.zoom == PageZoom.larger(than: 1))

        session.handle(.command(.find("Paragraph 100")))
        try await Self.waitUntil { recorder.statuses.contains("1 of 1") }
        #expect(recorder.documents.last?.top ?? 0 > 0, "the view moved to the match")
        session.handle(.command(.endFind))
        try await Self.waitUntil { recorder.statuses.last == .some(nil) }
    }

    @Test("ending the pane unlinks its tiles and closes its document")
    func ending() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let store = PaneTileStore()
        let session = Self.makeSession(recorder, tiles: store)
        Self.open(files.main, in: session)
        try await Self.waitUntil { !recorder.documents.isEmpty }
        session.handle(.requestTiles(PaneTileRequest(generation: 1, top: 0, bottom: PaneConversation.tileHeight)))
        try await Self.waitUntil { !recorder.tiles.isEmpty }
        let name = try #require(recorder.tiles.first).sharedMemoryName
        #expect(SharedMemory.exists(name: name))
        session.end()
        #expect(!SharedMemory.exists(name: name))
        #expect(store.names.isEmpty)
        #expect(session.document == nil)
        session.handle(.command(.zoomIn))
        #expect(session.pendingSteps == nil, "an ended pane does nothing")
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
