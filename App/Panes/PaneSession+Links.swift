import AppKit
import PeepCore

/// A pane's links and pop out (M8, #132).
extension PaneSession {
    // MARK: Links

    func click(_ point: PanePoint) async {
        guard let renderer, point.generation == generation,
            let url = try? await renderer.link(atLeft: point.left, top: point.top)
        else {
            return
        }
        let action = LinkPolicy.action(for: url, in: renderer.coordinator.linkContext)
        switch action {
        case .scrollToFragment(let fragment):
            await sendDocument(after: .fragment(fragment))
        case .openDocument(let file, let fragment):
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
                send(.status("Couldn’t open “\(file.lastPathComponent)”: the file doesn’t exist"))
                return
            }
            visit(file, fragment: fragment, top: 0, addsToHistory: true)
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

    /// Opens the file in a Peep window at the pane's position (`top`, pane pixels).
    func popOut(top: Int) async {
        guard let renderer, let file else {
            return
        }
        try? await renderer.scroll(toPixel: top)
        let line = try? await renderer.coordinator.currentSourceLine()
        _ = try? await renderer.takeScrollTop()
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
