import AppKit
import PeepCore

/// A pane's links and pop out (M8).
extension PaneSession {
    // MARK: Links

    /// Follows a link the reader clicked in the pane's page (`WebViewCoordinator.linkFollower`):
    /// Markdown files open in the pane (with back and forward), anchors scroll, web links go to
    /// the browser (in the background for a Command-click or middle-click, `.newTab`).
    func follow(_ url: URL, opening: LinkOpening = .normal) {
        guard let coordinator = renderer?.coordinator else {
            return
        }
        let action = LinkPolicy.action(for: url, in: coordinator.linkContext)
        switch action {
        case .scrollToFragment(let fragment):
            enqueue { session in
                if (try? await session.renderer?.coordinator.scroll(toFragment: fragment)) != true {
                    session.send(.status("No section named “#\(fragment.removingPercentEncoding ?? fragment)”"))
                }
            }
        case .openDocument(let file, let fragment):
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
                send(.status("Couldn’t open “\(file.lastPathComponent)”: the file doesn’t exist"))
                return
            }
            enqueue { session in
                if let coordinator = session.renderer?.coordinator, coordinator.hasLoadedPage,
                    session.history.indices.contains(session.historyIndex)
                {
                    session.history[session.historyIndex].sourceLine = try? await coordinator.currentSourceLine()
                }
                session.visit(file, fragment: fragment, line: nil, addsToHistory: true)
            }
        case .revealInFinder(let file):
            guard UITestHooks.opensLinksOutsideApp else {
                send(.status("UI test: would show in Finder: \(file.path(percentEncoded: false))"))
                return
            }
            opensOutside(.reveal(file))
        case .openExternal(let url):
            guard UITestHooks.opensLinksOutsideApp else {
                send(.status(Self.clipped("UI test: would open \(url.absoluteString)")))
                return
            }
            opensOutside(.open(url, activates: opening == .normal))
        case .blocked:
            send(.status(LinkPolicy.statusText(for: action)))
        }
    }

    /// Shows where the hovered link goes on the client's status line: what Copy Link would copy
    /// (a `file:` or web URL, never the page's internal `peep-doc` URL). Leaving the link puts
    /// back the find status, if a search is open.
    func hover(_ href: String) {
        guard let coordinator = renderer?.coordinator, !href.isEmpty else {
            if find != nil {
                sendFindStatus()
            } else {
                send(.status(nil))
            }
            return
        }
        guard let url = URL(string: href),
            let link = CopyableLink.url(for: url, token: coordinator.localResources.token),
            !Self.isBlocked(LinkPolicy.action(for: url, in: coordinator.linkContext))
        else {
            send(.status("Blocked link"))
            return
        }
        send(.status(Self.clipped(link.absoluteString)))
    }

    private static func isBlocked(_ action: LinkAction) -> Bool {
        if case .blocked = action { true } else { false }
    }

    /// Opens a link outside Peep: the browser or Finder.
    static func openOutsideApp(_ link: PaneOutsideLink) {
        switch link {
        case .open(let url, let activates):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = activates
            NSWorkspace.shared.open(url, configuration: configuration)
        case .reveal(let file):
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
    }

    // MARK: Pop out

    /// Opens the pane's file in a Peep window (a registered document, as Finder's open makes) at
    /// the pane's reading position, and brings Peep forward; the pane stays. A file already open
    /// in a window is scrolled there. Returns the document (for tests).
    @discardableResult
    func popOut() async -> MarkdownDocument? {
        guard let renderer, let file else {
            return nil
        }
        let coordinator = renderer.coordinator
        let line = coordinator.hasLoadedPage ? try? await coordinator.currentSourceLine() : nil
        let opened: NSDocument
        do {
            (opened, _) = try await NSDocumentController.shared.openDocument(withContentsOf: file, display: true)
        } catch {
            send(.status(Self.clipped("Couldn’t open a window: \(error.localizedDescription)")))
            return nil
        }
        activateApp()
        guard let document = opened as? MarkdownDocument else {
            return nil
        }
        if let line {
            for case let controller as DocumentWindowController in document.windowControllers {
                // A window still waiting for its first page scrolls once it loads.
                if controller.coordinator.hasLoadedPage {
                    try? await controller.coordinator.scroll(toSourceLine: line)
                } else {
                    controller.pendingSourceLine = line
                }
            }
        }
        return document
    }
}

/// A link a pane opens outside Peep.
enum PaneOutsideLink: Equatable {
    /// A web (or other app's) URL; `activates` brings that app forward.
    case open(URL, activates: Bool)
    /// A folder or file to show in Finder.
    case reveal(URL)
}
