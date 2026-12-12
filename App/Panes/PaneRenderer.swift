import AppKit
import PeepCore
import WebKit

/// Shows a Rex pane's page (M8): a `WebViewCoordinator` in a `PaneOverlayPanel` that Peep lays
/// over the pane, at the place `PanePlacing` reports.
///
/// The panel is never shown until a placement arrives, and hides whenever the pane isn't on
/// screen. It never becomes key, so Rex keeps the keyboard; the pointer (clicks, wheel, hover,
/// selection) goes to WebKit.
@MainActor
final class PaneRenderer {
    let coordinator: WebViewCoordinator
    let displayer: PageDisplayer
    let window: PaneOverlayPanel
    /// The colors the page shows (with the pane stylesheet) and their appearance.
    private(set) var theme: Theme
    private(set) var isDark: Bool
    private(set) var placement: PanePlacement?
    /// The diagram window (Open in Window on a diagram's controls), made on first use.
    private(set) var diagramPanel: DiagramPanelController?

    /// The page zoom (`PageZoom`).
    var zoom: Double {
        get { coordinator.webView.pageZoom }
        set { coordinator.webView.pageZoom = newValue }
    }

    init(theme: Theme, isDark: Bool) {
        self.theme = Self.paneTheme(theme)
        self.isDark = isDark
        coordinator = WebViewCoordinator(configuration: WebViewConfiguration.make(), theme: self.theme)
        displayer = PageDisplayer(coordinator: coordinator)
        window = PaneOverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 640))
        window.appearance = Self.appearance(isDark: isDark)
        window.container.fillColor = .themeBackground(self.theme.background)
        let webView = coordinator.webView
        webView.acceptsEveryFirstMouse = true
        webView.tracksMouseWhileInactive = true
        window.setContent(webView)
        coordinator.diagramWindowHandler = { [weak self] content in
            self?.showDiagramWindow(content)
        }
        // The web view's first load costs a fixed time on the main thread; start it while the
        // document renders (as a window does).
        coordinator.prepareForFirstLoad()
    }

    /// Closes the panel, its diagram window, and the page with it.
    func close() {
        displayer.cancel()
        diagramPanel?.close()
        diagramPanel = nil
        coordinator.linkFollower = nil
        coordinator.linkHoverHandler = nil
        coordinator.diagramWindowHandler = nil
        window.orderOut(nil)
        coordinator.webView.removeFromSuperview()
        window.close()
    }

    /// Moves the panel over the pane (just above the pane's Rex window), or hides it (nil).
    /// Ordering again on every call is what the tracker relies on after Rex raises its window.
    func place(_ placement: PanePlacement?) {
        self.placement = placement
        guard let placement else {
            window.orderOut(nil)
            return
        }
        if window.frame != placement.frame {
            window.setFrame(placement.frame, display: true)
        }
        window.cornerRadius = placement.cornerRadius
        window.order(.above, relativeTo: placement.rexWindowNumber)
    }

    /// Shows a diagram in its own window. Unlike the pane, that window is key and activates Peep
    /// (it has a title bar, zoom keys, and Escape to close).
    private func showDiagramWindow(_ content: WebViewCoordinator.DiagramWindowContent) {
        let panel = diagramPanel ?? DiagramPanelController()
        diagramPanel = panel
        panel.show(content, documentTitle: coordinator.webView.title ?? "", over: placement == nil ? nil : window)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Shows `theme` (with the pane stylesheet) in `isDark`'s appearance. Returns once the page
    /// holds it and its diagrams are drawn in its colors.
    func show(_ theme: Theme, isDark: Bool) async {
        self.theme = Self.paneTheme(theme)
        self.isDark = isDark
        window.appearance = Self.appearance(isDark: isDark)
        window.container.fillColor = .themeBackground(self.theme.background)
        coordinator.show(self.theme)
        await coordinator.pendingThemeSwap?.value
        await coordinator.pendingDiagramRender?.value
    }

    private static func appearance(isDark: Bool) -> NSAppearance? {
        NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    /// `theme` with the pane's own rules after it: a narrow column's padding.
    static func paneTheme(_ theme: Theme) -> Theme {
        guard !theme.stylesheet.hasSuffix(paneStylesheet) else {
            return theme
        }
        var pane = theme
        pane.stylesheet += "\n" + paneStylesheet
        return pane
    }

    /// A terminal pane is narrow: less padding.
    static let paneStylesheet = """
        /* Rex pane (M8) */
        @media screen and (max-width: 720px) {
          .markdown-body { padding: 16px 20px; }
        }
        """
}
