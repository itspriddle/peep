import AppKit
import PeepCore
import WebKit

/// Shows a Rex pane's page (M8): a `WebViewCoordinator` in a borderless window that Peep lays
/// over the pane, at the place `PanePlacing` reports.
///
/// The window is never shown until a placement arrives, and hides whenever the pane isn't on
/// screen.
@MainActor
final class PaneRenderer {
    let coordinator: WebViewCoordinator
    let displayer: PageDisplayer
    let window: NSWindow
    /// The colors the page shows (with the pane stylesheet) and their appearance.
    private(set) var theme: Theme
    private(set) var isDark: Bool
    private(set) var placement: PanePlacement?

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
        let frame = NSRect(x: 0, y: 0, width: 480, height: 640)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        coordinator.webView.frame = frame
        window.contentView = coordinator.webView
        coordinator.webView.appearance = Self.appearance(isDark: isDark)
    }

    /// Closes the window and the page with it.
    func close() {
        displayer.cancel()
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    /// Moves the window over the pane, or hides it (nil).
    func place(_ placement: PanePlacement?) {
        self.placement = placement
        guard let placement else {
            window.orderOut(nil)
            return
        }
        if window.frame != placement.frame {
            window.setFrame(placement.frame, display: true)
        }
        window.order(.above, relativeTo: placement.rexWindowNumber)
    }

    /// Shows `theme` (with the pane stylesheet) in `isDark`'s appearance. Returns once the page
    /// holds it and its diagrams are drawn in its colors.
    func show(_ theme: Theme, isDark: Bool) async {
        self.theme = Self.paneTheme(theme)
        self.isDark = isDark
        coordinator.webView.appearance = Self.appearance(isDark: isDark)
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
