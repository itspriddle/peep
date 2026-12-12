import AppKit
import PeepCore

/// A pane's links and pop out (M8).
extension PaneSession {
    // MARK: Links

    /// Follows a link the reader clicked in the pane's page: Markdown files open in the pane
    /// (with back and forward), anchors scroll, web links go to the browser.
    func follow(_ url: URL) {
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
            NSWorkspace.shared.activateFileViewerSelecting([file])
        case .openExternal(let url):
            guard UITestHooks.opensLinksOutsideApp else {
                send(.status(Self.clipped("UI test: would open \(url.absoluteString)")))
                return
            }
            NSWorkspace.shared.open(url)
        case .blocked:
            send(.status(LinkPolicy.statusText(for: action)))
        }
    }

    // MARK: Pop out

    /// Opens the file in a Peep window at the pane's reading position.
    func popOut() async {
        guard let renderer, let file else {
            return
        }
        let line = try? await renderer.coordinator.currentSourceLine()
        NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { document, _, error in
            MainActor.assumeIsolated {
                if let error {
                    NSLog("peep: pane pop-out failed: %@", error.localizedDescription)
                    return
                }
                guard let document, let line else {
                    return
                }
                for case let controller as DocumentWindowController in document.windowControllers {
                    if controller.coordinator.hasLoadedPage {
                        Task { try? await controller.coordinator.scroll(toSourceLine: line) }
                    } else {
                        controller.pendingSourceLine = line
                    }
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}
