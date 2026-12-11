import AppKit
import PeepCore

/// One Rex pane's document, as Peep.app renders it for `peep rex view` (M8, #132): the
/// conversation of `PaneConversation` on one connection.
///
/// The session owns a `MarkdownDocument` that no `NSDocumentController` knows (so opening the
/// same file in a window never finds it, and it never shows in Open Recent), with live reload
/// and Settings re-renders like a window's, and a `PaneRenderer` for its page. Links to other
/// Markdown files open in the same pane, with back and forward. The document's `peep.theme`
/// doesn't apply: the pane shows the terminal's colors, or the theme the client named.
///
/// Every step that touches the page runs in order (`enqueue`), so a tile is always cut from
/// the page its generation names. The pane client's scroll position (`scrolled`) is what a live
/// reload, a resize, a theme change, zoom, and find keep or start from.
@MainActor
final class PaneSession {
    /// A file shown in the pane, and where the reader was in it (for back and forward).
    private struct Visit {
        var file: URL
        var top: Int
    }

    /// Where the view goes after a page is shown.
    enum Position {
        /// A pixel row (a new file: 0; back or forward: where the reader was).
        case top(Int)
        /// A heading or anchor.
        case fragment(String)
        /// The reading position the client reported, kept through the change.
        case keep
    }

    let send: @MainActor (PaneMessage) -> Void
    private let disconnect: @MainActor () -> Void
    private let themeSettings: ThemeSettings
    let tiles: PaneTileStore
    let openedAt = Date()
    private(set) var renderer: PaneRenderer?
    private(set) var document: MarkdownDocument?
    private(set) var opener: String?
    private var history: [Visit] = []
    private var historyIndex = 0
    var generation = 0
    /// The client's view top, in pane pixels (its last `scrolled`, or the last `document`'s).
    var reportedTop = 0
    var pageHeight = 1
    /// The search in progress, if any.
    var find: PaneFindState?
    private var steps: Task<Void, Never>?
    private(set) var hasEnded = false

    init(
        themeSettings: ThemeSettings = .shared, tiles: PaneTileStore = PaneTileStore(),
        send: @escaping @MainActor (PaneMessage) -> Void, disconnect: @escaping @MainActor () -> Void
    ) {
        self.themeSettings = themeSettings
        self.tiles = tiles
        self.send = send
        self.disconnect = disconnect
    }

    /// The file the pane shows.
    var file: URL? { history.isEmpty ? nil : history[historyIndex].file }

    /// The work queued so far, for tests to await.
    var pendingSteps: Task<Void, Never>? { steps }

    // MARK: Messages

    func handle(_ message: PaneMessage) {
        guard !hasEnded else {
            return
        }
        switch message {
        case .open(let open):
            start(open)
        case .resize(let size):
            enqueue { await $0.relayout { $0.renderer?.resize(to: size) } }
        case .theme(let theme):
            enqueue { session in
                let (resolved, isDark) = session.resolve(theme)
                await session.relayout { await $0.renderer?.show(resolved, isDark: isDark) }
            }
        case .requestTiles(let request):
            enqueue { await $0.sendTile(request) }
        case .click(let point):
            enqueue { await $0.click(point) }
        case .command(let command):
            handle(command)
        case .queryState:
            if let file {
                send(
                    .state(
                        PaneState(
                            file: file.path(percentEncoded: false), openedAt: openedAt.timeIntervalSince1970,
                            opener: opener)))
            }
        case .document, .tile, .state, .status, .failure:
            // App-to-client messages; a client that sends one is broken.
            fail("Unexpected message.")
        }
    }

    private func handle(_ command: PaneCommand) {
        switch command {
        case .scrolled(let top):
            reportedTop = top
        case .back:
            go(by: -1)
        case .forward:
            go(by: 1)
        case .zoomIn:
            zoom { PageZoom.larger(than: $0) }
        case .zoomOut:
            zoom { PageZoom.smaller(than: $0) }
        case .zoomReset:
            zoom { _ in PageZoom.actualSize }
        case .popOut(let top):
            enqueue { await $0.popOut(top: top) }
        case .find(let query):
            enqueue { await $0.search(query) }
        case .findNext:
            enqueue { await $0.moveFind(by: 1) }
        case .findPrevious:
            enqueue { await $0.moveFind(by: -1) }
        case .endFind:
            enqueue { await $0.endFind() }
        }
    }

    /// Ends the pane: no more messages, the document closed, tiles the terminal didn't take
    /// unlinked.
    func end() {
        guard !hasEnded else {
            return
        }
        hasEnded = true
        steps?.cancel()
        steps = nil
        closeDocument()
        renderer?.close()
        tiles.removeAll()
    }

    // MARK: Opening

    private func start(_ open: PaneOpen) {
        guard renderer == nil else {
            fail("The pane is already open.")
            return
        }
        opener = open.opener
        let (theme, isDark) = resolve(open.theme)
        renderer = PaneRenderer(size: open.size, theme: theme, isDark: isDark)
        renderer?.coordinator.webContentProcessDidTerminate = { [weak self] in
            self?.webContentProcessDidTerminate()
        }
        visit(URL(filePath: open.file), fragment: nil, top: 0, addsToHistory: true)
    }

    /// Opens `url` in the pane, replacing the document shown.
    func visit(_ url: URL, fragment: String?, top: Int, addsToHistory: Bool) {
        let document: MarkdownDocument
        do {
            let type = try NSDocumentController.shared.typeForContents(of: url)
            document = try MarkdownDocument(contentsOf: url, ofType: type)
        } catch {
            let name = url.lastPathComponent
            if self.document == nil {
                send(.failure("Couldn’t open “\(name)”: \(error.localizedDescription)"))
            } else {
                send(.status("Couldn’t open “\(name)”"))
            }
            return
        }
        if addsToHistory {
            if !history.isEmpty {
                history[historyIndex].top = reportedTop
                history.removeSubrange((historyIndex + 1)...)
            }
            history.append(Visit(file: url, top: 0))
            historyIndex = history.count - 1
        }
        closeDocument()
        self.document = document
        find = nil
        send(.status(nil))
        renderer?.coordinator.documentFileURL = url
        document.addContentObserver(self)
        document.startLiveReload()
        pendingPosition = fragment.map(Position.fragment) ?? .top(top)
        if document.content != nil {
            documentContentDidChange()
        }
    }

    /// Where the next page shown goes; `.keep` once used.
    var pendingPosition: Position = .keep

    private func closeDocument() {
        document?.removeContentObserver(self)
        document?.close()
        document = nil
    }

    private func go(by offset: Int) {
        let index = historyIndex + offset
        guard history.indices.contains(index) else {
            return
        }
        history[historyIndex].top = reportedTop
        historyIndex = index
        let visit = history[index]
        self.visit(visit.file, fragment: nil, top: visit.top, addsToHistory: false)
    }

    // MARK: Helpers

    /// The theme and appearance a pane's `PaneTheme` asks for.
    func resolve(_ theme: PaneTheme) -> (Theme, isDark: Bool) {
        if let id = theme.themeID {
            return (themeSettings.theme(forWindowThemeID: id), theme.isDark)
        }
        if let palette = theme.palette {
            return (Theme.terminal(palette), palette.background.isDark)
        }
        return (themeSettings.defaultTheme, theme.isDark)
    }

    /// Runs `step` after every step before it.
    func enqueue(_ step: @escaping @MainActor (PaneSession) async -> Void) {
        let previous = steps
        steps = Task { [weak self] in
            await previous?.value
            guard let self, !self.hasEnded, !Task.isCancelled else {
                return
            }
            await step(self)
        }
    }

    private func fail(_ message: String) {
        send(.failure(message))
        disconnect()
    }

    /// `text` short enough for a message's text fields.
    static func clipped(_ text: String) -> String {
        guard text.utf8.count > 1024 else {
            return text
        }
        return String(text.prefix(1000)) + "…"
    }
}

/// The session shows its document's content as it changes (live reload, Settings).
extension PaneSession: DocumentContentObserver {
    func documentContentDidChange() {
        renderer?.displayer.contentDidChange()
        show()
    }

    func renderActivityDidChange() {}
}
