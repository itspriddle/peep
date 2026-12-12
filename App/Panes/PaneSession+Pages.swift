import AppKit
import PeepCore

/// Showing a pane's pages (M8).
extension PaneSession {
    func show() {
        guard let document, let page = document.content?.page(allowingRemoteImages: false) else {
            return
        }
        let position = pendingPosition
        pendingPosition = .keep
        let baseURL = renderer?.coordinator.documentURL(forFileAt: document.fileURL)
        enqueue { session in
            guard let renderer = session.renderer else {
                return
            }
            let shown = await withCheckedContinuation { continuation in
                renderer.displayer.display(
                    page, baseURL: baseURL, loaded: { _ in },
                    ready: { _ in continuation.resume(returning: true) },
                    failed: { continuation.resume(returning: false) })
            }
            guard shown else {
                return
            }
            await session.move(to: position)
            if let query = session.find?.query {
                await session.repeatFind(query)
            }
            session.sendState()
        }
    }

    private func move(to position: Position) async {
        guard let coordinator = renderer?.coordinator else {
            return
        }
        switch position {
        case .line(let line):
            if let line {
                try? await coordinator.scroll(toSourceLine: line)
            }
        case .fragment(let fragment):
            if (try? await coordinator.scroll(toFragment: fragment)) != true {
                send(.status("No section named “#\(fragment.removingPercentEncoding ?? fragment)”"))
            }
        case .keep:
            break
        }
    }

    /// Runs `change` (a theme or zoom change) keeping the reading position.
    func relayout(_ change: @MainActor (PaneSession) async -> Void) async {
        guard let coordinator = renderer?.coordinator else {
            return
        }
        let line = coordinator.hasLoadedPage ? try? await coordinator.currentSourceLine() : nil
        await change(self)
        if let line, coordinator.hasLoadedPage {
            try? await coordinator.scroll(toSourceLine: line)
        }
    }

    func zoom(_ level: @escaping @MainActor (Double) -> Double?) {
        enqueue { session in
            await session.relayout { session in
                guard let renderer = session.renderer, let zoom = level(renderer.zoom) else {
                    return
                }
                renderer.zoom = zoom
            }
        }
    }

    func webContentProcessDidTerminate() {
        guard renderer?.displayer.shouldRecoverFromCrash() == true else {
            send(.failure("The page couldn’t be shown."))
            return
        }
        pendingPosition = .keep
        show()
    }
}
