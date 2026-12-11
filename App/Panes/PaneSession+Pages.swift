import AppKit
import PeepCore

/// Showing a pane's pages and cutting its tiles (M8, #132).
extension PaneSession {
    // MARK: Showing pages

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
            if case .keep = position, renderer.coordinator.hasLoadedPage {
                // The swap keeps the reading position at the view's top: put it where the client is.
                try? await renderer.scroll(toPixel: session.reportedTop)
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
            if let query = session.find?.query {
                await session.repeatFind(query)
            }
            await session.sendDocument(after: position)
        }
    }

    /// Sends a new `document` with the view at `position`, then scrolls the page back to its top.
    func sendDocument(after position: Position) async {
        guard let renderer, let file else {
            return
        }
        var top = (try? await renderer.takeScrollTop()) ?? 0
        switch position {
        case .top(let pixels):
            top = pixels
        case .fragment(let fragment):
            if (try? await renderer.coordinator.scroll(toFragment: fragment)) == true {
                top = (try? await renderer.takeScrollTop()) ?? 0
            } else {
                top = 0
                send(.status("No section named “#\(fragment.removingPercentEncoding ?? fragment)”"))
            }
        case .keep:
            break
        }
        pageHeight = (try? await renderer.pageHeight()) ?? 1
        top = max(0, min(top, pageHeight - 1))
        generation += 1
        reportedTop = top
        let title = document?.content?.page.title ?? file.lastPathComponent
        send(
            .document(
                PaneDocument(
                    generation: generation, pixelWidth: renderer.size.pixelWidth, pixelHeight: pageHeight,
                    file: file.path(percentEncoded: false), title: Self.clipped(title), top: top)))
    }

    /// Runs `change` (a resize, theme, or zoom) keeping the reading position, then sends the
    /// new page.
    func relayout(_ change: @MainActor (PaneSession) async -> Void) async {
        guard let renderer else {
            return
        }
        var line: Double?
        if renderer.coordinator.hasLoadedPage {
            try? await renderer.scroll(toPixel: reportedTop)
            line = try? await renderer.coordinator.currentSourceLine()
            _ = try? await renderer.takeScrollTop()
        }
        await change(self)
        guard renderer.coordinator.hasLoadedPage else {
            return
        }
        if let line {
            try? await renderer.coordinator.scroll(toSourceLine: line)
        }
        await sendDocument(after: .keep)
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

    // MARK: Tiles

    func sendTile(_ request: PaneTileRequest) async {
        guard let renderer, request.generation == generation, request.top < pageHeight else {
            return
        }
        let bottom = min(request.bottom, pageHeight, request.top + PaneConversation.tileHeight)
        guard bottom > request.top else {
            return
        }
        do {
            let pixels = try await renderer.tile(top: request.top, bottom: bottom)
            let links = (try? await renderer.links(top: request.top, bottom: bottom)) ?? []
            guard request.generation == generation, !hasEnded else {
                return
            }
            let name = try tiles.store(pixels)
            send(
                .tile(
                    PaneTile(
                        generation: request.generation, top: request.top, width: renderer.size.pixelWidth,
                        height: bottom - request.top, sharedMemoryName: name, links: links)))
        } catch {
            NSLog("peep: pane tile failed: %@", String(describing: error))
        }
    }
}
