import Foundation
import PeepCore

/// Puts rendered pages in a `WebViewCoordinator`'s web view, one at a time and in order: swapped
/// into the loaded page in place while the base URL and CSP are unchanged, else loaded (keeping
/// the reading position of a page already shown). Shared by document windows and anything else
/// that displays a document (#130); what a display does once the page is in is the caller's.
@MainActor
final class PageDisplayer {
    let coordinator: WebViewCoordinator

    private var displayTask: Task<Void, Never>?
    /// The base URL of the loaded page; content swaps in place only while it is unchanged.
    private var loadedBaseURL: URL?
    /// The CSP of the loaded page. A swap keeps it, so a page that needs another one is loaded.
    private var loadedContentSecurityPolicy: ContentSecurityPolicy?
    /// Whether a page has been put in the web view yet.
    private(set) var hasShownPage = false
    private var canRecoverFromCrash = true

    init(coordinator: WebViewCoordinator) {
        self.coordinator = coordinator
    }

    /// Shows `page`. Display tasks run one at a time, in order; one that a newer one superseded
    /// before it started is skipped. Once the page is in, `loaded` is called with whether it was
    /// the first page; then, after a mermaid page's diagrams are drawn (they change its layout,
    /// #117), `ready`. Neither is called when the display is skipped or the load fails
    /// (cancelled by a newer one, or the web content process exited); `failed` is, then.
    func display(
        _ page: RenderedPage,
        baseURL: URL?,
        loaded: @escaping @MainActor (_ isFirstPage: Bool) -> Void,
        ready: @escaping @MainActor (_ isFirstPage: Bool) async -> Void,
        failed: (@MainActor () -> Void)? = nil
    ) {
        let previous = displayTask
        previous?.cancel()
        displayTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, let self else {
                failed?()
                return
            }
            do {
                try await loadOrSwap(page, baseURL: baseURL)
            } catch {
                // A newer load cancelled this one, or the web content process exited (see
                // `shouldRecoverFromCrash()`); nothing else to show.
                failed?()
                return
            }
            let isFirstPage = !hasShownPage
            hasShownPage = true
            loaded(isFirstPage)
            if page.hasMermaidBlocks {
                await coordinator.pendingDiagramRender?.value
            }
            await ready(isFirstPage)
        }
    }

    /// Stops the display in flight (the document closed).
    func cancel() {
        displayTask?.cancel()
        displayTask = nil
    }

    /// The content changed: a crash of the web content process may be recovered from again.
    func contentDidChange() {
        canRecoverFromCrash = true
    }

    /// Whether to show the page again after the web content process exited: true once per
    /// content change, so a page that crashes WebKit can't loop.
    func shouldRecoverFromCrash() -> Bool {
        guard canRecoverFromCrash else {
            return false
        }
        canRecoverFromCrash = false
        return true
    }

    private func loadOrSwap(_ page: RenderedPage, baseURL: URL?) async throws {
        if coordinator.hasLoadedPage, baseURL == loadedBaseURL,
            page.contentSecurityPolicy == loadedContentSecurityPolicy
        {
            try await coordinator.updateContent(with: page, baseURL: baseURL)
        } else if coordinator.hasLoadedPage {
            let position = try? await coordinator.readingPosition()
            try await coordinator.load(page, baseURL: baseURL)
            if let position {
                try await coordinator.restore(position)
            }
        } else {
            try await coordinator.load(page, baseURL: baseURL)
            LaunchTiming.mark("pageLoaded")
        }
        loadedBaseURL = baseURL
        loadedContentSecurityPolicy = page.contentSecurityPolicy
    }
}
