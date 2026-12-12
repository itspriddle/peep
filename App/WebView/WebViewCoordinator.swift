import AppKit
import PeepCore
import WebKit

/// Owns one window's `WKWebView`: loads pages, swaps content in place, and talks to the page
/// through the app-script bridge (`WebViewCoordinator+Bridge.swift`). It is the web view's
/// navigation and UI delegate; the navigation policy lives in `WebViewCoordinator+Navigation.swift`.
///
/// One per document window, created and kept by `DocumentWindowController`. The SwiftUI view
/// tree only embeds `webView` (`MarkdownWebView`); it never loads content.
@MainActor
final class WebViewCoordinator: NSObject {
    let webView: DocumentWebView

    /// Serves this window's `peep-doc` URLs (scoped local images).
    let localResources: LocalResourceSchemeHandler

    /// Whether a page has finished loading. Bridge calls need a loaded page.
    private(set) var hasLoadedPage = false

    /// The main-frame URL of the load this coordinator started and has not yet allowed.
    /// The navigation policy allows exactly that one `.other` navigation per load.
    var expectedLoadURL: URL?

    /// Called after the web content process exits; the owner loads the page again.
    var webContentProcessDidTerminate: (@MainActor () -> Void)?

    private var pendingLoads: [ObjectIdentifier: CheckedContinuation<Void, any Error>] = [:]

    // MARK: Theme (#34)

    /// The theme this web view shows: every full load embeds it, and `show(_:)` swaps a new one
    /// into the loaded page in place. Paints the under-page area.
    private(set) var theme: Theme
    /// The theme in the loaded page's `peep-theme` style element; nil for a page that isn't a
    /// rendered document (the first-load preparation page, test pages).
    private(set) var loadedTheme: Theme?
    /// The in-place swap `show(_:)` started, if any (for tests). It returns once the page holds
    /// `theme` (or a load replaced it).
    private(set) var pendingThemeSwap: Task<Void, Never>?
    /// The `replaceTheme` script in flight, if any. One at a time: while it runs, `loadedTheme`
    /// is still the page's previous theme, so another swap waits for it rather than comparing
    /// against that.
    private var themeScriptInFlight: Task<Bool, any Error>?
    /// Counts full loads, so a swap that finishes after a new load started doesn't claim the new
    /// page holds its theme.
    private(set) var pageGeneration = 0

    // MARK: Links (#19, `WebViewCoordinator+Navigation.swift`)

    /// What the window's link status overlay shows (hovered link, link messages).
    let linkStatus = LinkStatus()
    /// The shown document's file, so links to it stay in-page. Set by the window controller.
    var documentFileURL: URL?
    /// Performs every link action except in-page scrolling (opening documents and URLs).
    var linkHandler: ((LinkAction, LinkOpening) -> Void)?
    /// Takes every followed link (clicks, the context menu's Open Link items) in place of
    /// in-page scrolling and `linkHandler`: a Rex pane's session (`PaneSession.follow(_:opening:)`),
    /// which applies `LinkPolicy` itself. Nil for document windows.
    var linkFollower: ((URL, LinkOpening) -> Void)?
    /// Gets each hovered link's resolved URL from `LinkHover.js` (bounded, untrusted; "" when no
    /// link is hovered), besides `linkStatus`: a Rex pane sends it to its status line.
    var linkHoverHandler: ((String) -> Void)?
    /// Where Open in Window on a diagram's controls goes (`+DiagramWindow.swift`).
    var diagramWindowHandler: ((DiagramWindowContent) -> Void)?
    /// The link and image under the last context menu (`ContextMenuLink.js`), for Share.
    var contextMenuTarget = ContextMenuTarget()

    /// The reader's style controls (#37) every page this coordinator loads starts with. Set it
    /// before the first load; after a change, `applyUserStyleToPage()`
    /// (`WebViewCoordinator+UserStyle.swift`) updates the loaded page in place.
    var userStyle = UserStyle.themeDefaults

    /// Whether clicking a heading folds its section (`WebViewCoordinator+Sections.swift`). Set
    /// it before the first load; after a change, `applyCollapsibleSectionsToPage()` updates the
    /// loaded page.
    var collapsibleSections = false

    // MARK: Diagrams (#117, `WebViewCoordinator+Diagrams.swift`)

    /// The loaded page's diagrams: whether it has mermaid blocks to draw
    /// (`RenderedPage.hasMermaidBlocks`, false when Settings > Markdown > Render diagrams is
    /// off), whether mermaid is in it yet, and in which colors they were drawn.
    var diagrams = DiagramPageState()
    /// The diagram work last started (load, swap, theme, appearance), if any. Each waits for
    /// the one before it. The window awaits it before scrolling a mermaid page; tests too.
    var pendingDiagramRender: Task<Void, Never>?

    /// Find in page (#25, `WebViewCoordinator+Find.swift`): the find bar's state and commands,
    /// sharing the system find pasteboard (#42).
    private(set) lazy var find = FindInPage(host: self, pasteboard: NSPasteboard(name: .find))

    /// - Parameter configuration: a fresh configuration (`WebViewConfiguration.make()`); this
    ///   coordinator installs its own `peep-doc` scheme handler on it, so it can't be reused.
    init(
        configuration: WKWebViewConfiguration = WebViewConfiguration.make(),
        theme: Theme = ThemeRegistry.bundled.defaultTheme
    ) {
        self.theme = theme
        let localResources = LocalResourceSchemeHandler()
        configuration.setURLSchemeHandler(localResources, forURLScheme: DocumentURLScheme.name)
        self.localResources = localResources
        webView = DocumentWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        // Pinch-to-zoom: each window's own magnification (#26).
        webView.allowsMagnification = true
        // Behind and around the page (rubber-band overscroll): the theme background.
        webView.themeUnderPageBackgroundColor = .themeBackground(theme.background)
        // A fresh WKWebView paints white until its first page draws. Make it transparent, so the
        // window's theme-colored background shows instead (no white flash in dark mode). Hiding
        // it until the load finished didn't work: WebKit doesn't paint a hidden view, so showing
        // it put WebKit's white up for a frame or two before the page arrived.
        webView.hideOpaqueBackground()
        webView.setAccessibilityIdentifier("document-web-view")
        webView.copyLinkHandler = { [weak self] in self?.copyContextMenuLink() }
        webView.copyImageHandler = { [weak self] in self?.copyContextMenuImage() }
        webView.isLocalImageUnderContextMenu = { [weak self] in self?.contextMenuLocalImage != nil }
        webView.shareItemsHandler = { [weak self] in self?.contextMenuShareItems() ?? [] }
        webView.dragPasteboardHandler = { [weak self] pasteboard in self?.rewriteDocumentLinks(on: pasteboard) }
        webView.appearanceDidChange = { [weak self] in self?.scheduleDiagramRender() }
        webView.configuration.userContentController.add(
            ContextMenuTargetMessageHandler(coordinator: self), contentWorld: AppScripts.world,
            name: ContextMenuTargetMessageHandler.name)
        // Hover reports from `LinkHover.js`, accepted from the app's content world only.
        webView.configuration.userContentController.add(
            LinkHoverMessageHandler(coordinator: self), contentWorld: AppScripts.world,
            name: LinkHoverMessageHandler.name)
        // Open in Window clicks from `DiagramControls.js`, accepted from the app's content world only.
        webView.configuration.userContentController.add(
            DiagramWindowMessageHandler(coordinator: self), contentWorld: AppScripts.world,
            name: DiagramWindowMessageHandler.name)
    }

    /// Scopes local image access to the document at `fileURL` (its `LocalResourceRoot`) and
    /// returns the `peep-doc` URL to load its page at (the `baseURL` for `load`), so relative
    /// images resolve against the document. Nil, and no local images, when there is no file.
    func documentURL(forFileAt fileURL: URL?) -> URL? {
        localResources.scope(toDocumentAt: fileURL)
    }

    /// The URL of the blank page `prepareForFirstLoad()` loads: distinct from every real load's
    /// URL (`about:blank` without a base URL), so the navigation policy's one allowed load per
    /// `expectedLoadURL` stays unambiguous.
    static let preparationURL = URL(string: "about:blank#peep-prepare")

    /// Whether `url` is `preparationURL` as WebKit reports it. WebKit on macOS 26 percent-encodes
    /// the `#` of a base URL (`about:blank%23peep-prepare`, in the navigation action and in
    /// `webView.url`); macOS 27 keeps it. Both forms match.
    static func isPreparationURL(_ url: URL?) -> Bool {
        guard let url, let preparationURL else {
            return false
        }
        return url == preparationURL || url.absoluteString.removingPercentEncoding == preparationURL.absoluteString
    }

    /// Starts the web view's first load, of an empty page, before there is a page to show (the
    /// document is still rendering off the main actor, #32). A web view's first load costs a
    /// fixed 15-30 ms on the main thread (attaching its web content process); paying it here,
    /// while the window is built, overlaps it with the render, so the page load after the
    /// render is cheap. The next `load` replaces the page, finished or not. Does nothing once a
    /// load has started.
    func prepareForFirstLoad() {
        guard !hasLoadedPage, expectedLoadURL == nil, webView.url == nil else {
            return
        }
        expectedLoadURL = Self.preparationURL
        webView.loadHTMLString(
            #"<!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'"><title></title>"#,
            baseURL: Self.preparationURL)
    }

    /// Loads a full page and waits for it to finish. Replaces whatever was loaded, including the
    /// scroll position; use `replaceContent(with:)` to keep it.
    ///
    /// - Parameter baseURL: resolves relative URLs in the page: the document's
    ///   `documentURL(forFileAt:)`.
    ///
    /// The page gets the current `theme` and `userStyle`, so a load never paints another look
    /// first and then jumps. If either changed while it loaded, it is swapped in before this
    /// returns. The page text is put together off the main actor: for a large document,
    /// joining it with the styles takes milliseconds (#32).
    func load(_ page: RenderedPage, baseURL: URL?) async throws {
        let theme = theme
        let style = userStyle
        let html = await Task.detached(priority: .userInitiated) {
            page.html(theme: theme, userStyle: style)
        }.value
        try await load(html: html, baseURL: baseURL)
        loadedTheme = theme
        // The theme or the style changed while the page was loading.
        try await swapThemeIfNeeded()
        if userStyle != style {
            try await applyUserStyleToPage()
        }
        // A new page starts with collapsible sections off.
        if collapsibleSections {
            try await applyCollapsibleSectionsToPage()
        }
        // Only a page with mermaid blocks loads mermaid (in the background).
        diagrams.hasMermaidBlocks = page.hasMermaidBlocks
        scheduleDiagramRender()
    }

    /// Loads a complete HTML page and waits for it to finish. `html` must be a page built by
    /// `HTMLDocument` (CSP, theme); tests also use it for hand-written hostile pages.
    func load(html: String, baseURL: URL?) async throws {
        loadedTheme = nil
        pageGeneration += 1
        diagrams = DiagramPageState()
        expectedLoadURL = baseURL ?? URL(string: "about:blank")
        LaunchTiming.mark("loadStarted")
        guard let navigation = webView.loadHTMLString(html, baseURL: baseURL) else {
            return
        }
        try await withCheckedThrowingContinuation { continuation in
            pendingLoads[ObjectIdentifier(navigation)] = continuation
        }
        hasLoadedPage = true
    }

    /// Shows `theme`: paints the under-page area at once and swaps the theme into the loaded
    /// page in place (`DocumentBridge.js` `replaceTheme`), keeping the reading position, the
    /// find highlights, the zoom, and the page's CSP. No reload. Without a loaded page, the next
    /// `load` uses it.
    func show(_ theme: Theme) {
        guard theme != self.theme else {
            return
        }
        self.theme = theme
        webView.themeUnderPageBackgroundColor = .themeBackground(theme.background)
        pendingThemeSwap = Task { [weak self] in
            try? await self?.swapThemeIfNeeded()
        }
    }

    /// Swaps `theme` into the loaded page if the page has another one. Runs after every load
    /// and theme change, so whichever finishes last, the page ends with the current theme.
    ///
    /// Swaps run one at a time and the check repeats after each: a switch away and straight back
    /// (A to B to A) while the swap to B is in flight must still end on A, though `loadedTheme`
    /// says A until that swap lands.
    private func swapThemeIfNeeded() async throws {
        while hasLoadedPage, let loadedTheme, loadedTheme != theme {
            if let inFlight = themeScriptInFlight {
                // Done means `loadedTheme` and `themeScriptInFlight` are already updated (the
                // task does both before it returns), so the check above sees the result.
                _ = try? await inFlight.value
                continue
            }
            let task = startThemeScript(theme)
            // A page without a theme element, or a new load started (it swaps in its own).
            guard try await task.value else {
                return
            }
            // A theme of another darkness redraws the diagrams in its colors.
            scheduleDiagramRender()
        }
    }

    /// Sends `theme` to the page as the one script in flight. Before the task returns, it clears
    /// `themeScriptInFlight` and, if the page took the theme and is still the same load, sets
    /// `loadedTheme`. Returns whether it did.
    private func startThemeScript(_ theme: Theme) -> Task<Bool, any Error> {
        let generation = pageGeneration
        let task = Task {
            defer { themeScriptInFlight = nil }
            guard try await replaceTheme(css: theme.layerCSS), generation == pageGeneration else {
                return false
            }
            loadedTheme = theme
            return true
        }
        themeScriptInFlight = task
        return task
    }

    enum LoadError: Error, Equatable {
        /// The web content process exited before the page finished loading.
        case webContentProcessTerminated
    }

    private func finish(_ navigation: WKNavigation?, error: (any Error)?) {
        guard let navigation, let continuation = pendingLoads.removeValue(forKey: ObjectIdentifier(navigation))
        else {
            return
        }
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }
}

extension WebViewCoordinator: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(policy(for: navigationAction))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        finish(navigation, error: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
        finish(navigation, error: error)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error
    ) {
        finish(navigation, error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        for continuation in pendingLoads.values {
            continuation.resume(throwing: LoadError.webContentProcessTerminated)
        }
        pendingLoads.removeAll()
        hasLoadedPage = false
        webContentProcessDidTerminate?()
    }
}

extension WebViewCoordinator: WKUIDelegate {
    /// The viewer never opens web view windows (`target="_blank"`, `window.open`). The context
    /// menu's "Open Link in New Window" lands here: it follows the link through the navigation
    /// policy, as a new-tab open.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            followLink(url, opening: .newTab)
        }
        return nil
    }
}
