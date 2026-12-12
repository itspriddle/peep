import AppKit
import PeepCore

/// One Rex pane's document, as Peep.app shows it for `peep rex view` (M8): the conversation of
/// `PaneConversation` on one connection.
///
/// The session owns a `MarkdownDocument` that no `NSDocumentController` knows (so opening the
/// same file in a window never finds it, and it never shows in Open Recent), with live reload
/// and Settings re-renders like a window's, and a `PaneRenderer` whose window `PanePlacing`
/// keeps over the pane. Links to other Markdown files open in the same pane, with back and
/// forward. The document's `peep.theme` doesn't apply: the pane shows the terminal's colors,
/// or the theme the client named.
///
/// Every step that touches the page runs in order (`enqueue`).
@MainActor
final class PaneSession {
    /// A file shown in the pane, and where the reader was in it (for back and forward).
    struct Visit {
        var file: URL
        var sourceLine: Double?
    }

    /// Where the view goes after a page is shown.
    enum Position {
        /// A source line (back or forward: where the reader was), or the top (nil).
        case line(Double?)
        /// A heading or anchor.
        case fragment(String)
        /// Wherever the page swap leaves it (a live reload or Settings change).
        case keep
    }

    let send: @MainActor (PaneMessage) -> Void
    private let disconnect: @MainActor () -> Void
    private let themeSettings: ThemeSettings
    private let placing: any PanePlacing
    let openedAt = Date()
    private(set) var renderer: PaneRenderer?
    private(set) var document: MarkdownDocument?
    private(set) var pane: RexPaneID?
    private(set) var opener: String?
    var history: [Visit] = []
    var historyIndex = 0
    /// The search in progress, if any.
    var find: PaneFindState?
    /// Where the next page shown goes; `.keep` once used.
    var pendingPosition: Position = .keep
    private var steps: Task<Void, Never>?
    /// The last `overlay` sent (the client starts out showing its own screen).
    private var lastOverlay = PaneOverlay(isShown: false)
    private(set) var hasEnded = false
    /// Where the copy key writes the selection (tests use their own).
    var pasteboard: NSPasteboard = .general
    /// Whether scroll keys animate (also off while the reader prefers reduced motion; tests turn
    /// it off to read positions at once).
    var scrollsSmoothly = true
    /// Opens links that leave Peep (the browser, Finder); tests record them instead.
    var opensOutside: @MainActor (PaneOutsideLink) -> Void = PaneSession.openOutsideApp
    /// Brings Peep forward after a pop out (tests leave the app as it is).
    var activateApp: @MainActor () -> Void = { NSApp.activate(ignoringOtherApps: true) }

    init(
        themeSettings: ThemeSettings = .shared, placing: any PanePlacing = NoPanePlacing(),
        send: @escaping @MainActor (PaneMessage) -> Void, disconnect: @escaping @MainActor () -> Void
    ) {
        self.themeSettings = themeSettings
        self.placing = placing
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
        case .resize(let grid):
            if let pane {
                placing.update(pane, grid: grid)
            }
        case .theme(let theme):
            enqueue { session in
                let (resolved, isDark) = session.resolve(theme)
                await session.relayout { await $0.renderer?.show(resolved, isDark: isDark) }
            }
        case .command(let command):
            handle(command)
        case .queryState:
            sendState()
        case .listPanes:
            // About every pane, not this one: `PaneServer` answers it.
            break
        case .state, .overlay, .status, .failure, .panes:
            // App-to-client messages; a client that sends one is broken.
            fail("Unexpected message.")
        }
    }

    private func handle(_ command: PaneCommand) {
        switch command {
        case .scroll(let scroll):
            enqueue { await $0.scroll(scroll) }
        case .copy:
            enqueue { await $0.copySelection() }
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
        case .popOut:
            enqueue { await $0.popOut() }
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

    /// Ends the pane: no more messages, the window and the document closed.
    func end() {
        guard !hasEnded else {
            return
        }
        hasEnded = true
        steps?.cancel()
        steps = nil
        if let pane {
            placing.stopFollowing(pane)
        }
        closeDocument()
        renderer?.close()
    }

    func sendState() {
        guard let file else {
            return
        }
        let title = document?.content?.page.title ?? ""
        send(
            .state(
                PaneState(
                    file: file.path(percentEncoded: false),
                    title: Self.clipped(title.isEmpty ? file.lastPathComponent : title),
                    openedAt: openedAt.timeIntervalSince1970, opener: opener)))
    }

    /// This pane as `listPanes` lists it; nil before it has opened a file, and once it ends.
    var summary: PaneSummary? {
        guard let pane, let file, !hasEnded else {
            return nil
        }
        return PaneSummary(
            rexBlock: pane.block, rexSession: pane.session, file: file.path(percentEncoded: false),
            openedAt: openedAt.timeIntervalSince1970, opener: opener)
    }

    // MARK: Opening

    private func start(_ open: PaneOpen) {
        guard renderer == nil else {
            fail("The pane is already open.")
            return
        }
        opener = open.opener
        let (theme, isDark) = resolve(open.theme)
        let renderer = PaneRenderer(theme: theme, isDark: isDark)
        self.renderer = renderer
        renderer.coordinator.webContentProcessDidTerminate = { [weak self] in
            self?.webContentProcessDidTerminate()
        }
        // Clicks in the overlay go to the session (the same pane, history), not to windows.
        renderer.coordinator.linkFollower = { [weak self] url, opening in
            self?.follow(url, opening: opening)
        }
        renderer.coordinator.linkHoverHandler = { [weak self] href in
            self?.hover(href)
        }
        let pane = RexPaneID(block: open.rexBlock, session: open.rexSession)
        self.pane = pane
        placing.follow(pane, grid: open.grid) { [weak self] state in
            self?.place(state)
        }
        placing.setOverlayWindow(renderer.window.windowNumber, for: pane)
        renderer.window.onPointerDown = { [weak self] in
            self?.placing.focus(pane)
        }
        visit(URL(filePath: open.file), fragment: nil, line: nil, addsToHistory: true)
    }

    /// Moves the window over the pane, or hides it; tells the client when the window starts or
    /// stops covering the pane, or the reason it's hidden changes.
    private func place(_ state: PanePlacementState) {
        guard let renderer, !hasEnded else {
            return
        }
        renderer.place(state.placement)
        let overlay = PaneOverlay(isShown: state.placement != nil, reason: state.reason?.message)
        if overlay != lastOverlay {
            lastOverlay = overlay
            send(.overlay(overlay))
        }
    }

    /// Opens `url` in the pane, replacing the document shown.
    func visit(_ url: URL, fragment: String?, line: Double?, addsToHistory: Bool) {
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
                history.removeSubrange((historyIndex + 1)...)
            }
            history.append(Visit(file: url, sourceLine: nil))
            historyIndex = history.count - 1
        }
        closeDocument()
        self.document = document
        find = nil
        send(.status(nil))
        renderer?.coordinator.documentFileURL = url
        document.addContentObserver(self)
        document.startLiveReload()
        pendingPosition = fragment.map(Position.fragment) ?? .line(line)
        if document.content != nil {
            documentContentDidChange()
        }
    }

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
        enqueue { session in
            if let coordinator = session.renderer?.coordinator, coordinator.hasLoadedPage {
                session.history[session.historyIndex].sourceLine = try? await coordinator.currentSourceLine()
            }
            session.historyIndex = index
            let visit = session.history[index]
            session.visit(visit.file, fragment: nil, line: visit.sourceLine, addsToHistory: false)
        }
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
