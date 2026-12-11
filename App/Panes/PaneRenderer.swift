import AppKit
import CoreGraphics
import PeepCore
import WebKit

/// Draws a Rex pane's page (M8, #132): a `WebViewCoordinator` in a window that is never shown,
/// sized to the pane, whose page is cut into tiles of RGBA pixels at the pane's exact width.
///
/// Offscreen web views run no animation frames, so nothing here waits for one: tiles come from
/// `WKWebView.pdf(configuration:)` of a page rectangle, rasterized off the main actor. The page
/// stays scrolled to the top (the pane client scrolls); positions are read by scrolling there
/// and back (`takeScrollTop()`).
///
/// Units: pane pixels are device pixels; the web view is `pixelWidth / scale` points wide, and
/// at `zoom` (`pageZoom`) a CSS pixel is `zoom` points, so `zoom * scale` pane pixels.
@MainActor
final class PaneRenderer {
    let coordinator: WebViewCoordinator
    let displayer: PageDisplayer
    private let window: NSWindow
    private(set) var size: PaneSize
    /// The colors the page shows (with the pane stylesheet) and their appearance.
    private(set) var theme: Theme
    private(set) var isDark: Bool

    /// The page zoom (`PageZoom`).
    var zoom: Double {
        get { coordinator.webView.pageZoom }
        set { coordinator.webView.pageZoom = newValue }
    }

    /// Pane pixels per CSS pixel.
    var pixelsPerCSSPixel: Double { zoom * size.scale }

    init(size: PaneSize, theme: Theme, isDark: Bool) {
        self.size = size
        self.theme = Self.paneTheme(theme)
        self.isDark = isDark
        coordinator = WebViewCoordinator(configuration: WebViewConfiguration.make(isPane: true), theme: self.theme)
        displayer = PageDisplayer(coordinator: coordinator)
        window = NSWindow(
            contentRect: Self.frame(for: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        coordinator.webView.frame = Self.frame(for: size)
        window.contentView = coordinator.webView
        coordinator.webView.appearance = Self.appearance(isDark: isDark)
    }

    /// Closes the hidden window and the page with it.
    func close() {
        displayer.cancel()
        window.contentView = nil
        window.close()
    }

    /// The pane changed size: the page lays out again at the new width.
    func resize(to size: PaneSize) {
        self.size = size
        let frame = Self.frame(for: size)
        window.setContentSize(frame.size)
        coordinator.webView.frame = frame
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

    // MARK: Positions

    /// The page's height in pane pixels (at least 1).
    func pageHeight() async throws -> Int {
        max(1, pixels(try await coordinator.pageHeight()))
    }

    /// Scrolls the page's view to the pane pixel row `top` (to read or keep a position there).
    func scroll(toPixel top: Int) async throws {
        try await coordinator.scroll(toTop: css(top))
    }

    /// Where the page's view is, in pane pixels; scrolls it back to the top.
    func takeScrollTop() async throws -> Int {
        pixels(try await coordinator.takeScrollTop())
    }

    // MARK: Links

    /// The links in the page rows `top..<bottom` (pane pixels), with URLs as Copy Link would
    /// copy them (never a `peep-doc:` URL).
    func links(top: Int, bottom: Int) async throws -> [PaneLink] {
        let token = coordinator.localResources.token
        let boxes = try await coordinator.linkBoxes(top: css(top), bottom: css(bottom))
        return boxes.prefix(PaneLimits.maximumLinksPerTile).compactMap { box in
            let shown = CopyableLink.url(for: box.url, token: token)?.absoluteString ?? box.url.absoluteString
            guard shown.utf8.count <= PaneLimits.maximumText else {
                return nil
            }
            let left = max(0, min(pixels(box.left), PaneLimits.maximumPanePixels))
            let top = max(0, min(pixels(box.top), PaneLimits.maximumPagePixels))
            return PaneLink(
                left: left, top: top, width: min(max(0, pixels(box.width)), PaneLimits.maximumPanePixels),
                height: min(max(0, pixels(box.height)), PaneLimits.maximumPanePixels), url: shown)
        }
    }

    /// The resolved URL of the link at a pane pixel point of the page.
    func link(atLeft left: Int, top: Int) async throws -> URL? {
        try await coordinator.link(atLeft: css(left), top: css(top))
    }

    // MARK: Tiles

    /// The page rows `top..<bottom` (pane pixels) at the pane's width, as RGBA bytes (8 bits per
    /// channel, opaque), drawn over the theme's background.
    func tile(top: Int, bottom: Int) async throws -> Data {
        let configuration = WKPDFConfiguration()
        let pointsPerPixel = 1 / size.scale
        configuration.rect = CGRect(
            x: 0, y: Double(top) * pointsPerPixel, width: Double(size.pixelWidth) * pointsPerPixel,
            height: Double(bottom - top) * pointsPerPixel)
        let pdf = try await coordinator.webView.pdf(configuration: configuration)
        let width = size.pixelWidth
        let height = bottom - top
        let background = isDark ? theme.background.dark : theme.background.light
        let pixels = await Task.detached(priority: .userInitiated) {
            Self.rasterize(pdf: pdf, width: width, height: height, background: background)
        }.value
        guard let pixels else {
            throw PaneRendererError.rasterizing
        }
        return pixels
    }

    /// Draws the first page of `pdf` into `width` by `height` RGBA pixels, scaled to fill them.
    nonisolated static func rasterize(pdf: Data, width: Int, height: Int, background: ThemeColor) -> Data? {
        guard width > 0, height > 0, let provider = CGDataProvider(data: pdf as CFData),
            let document = CGPDFDocument(provider), let page = document.page(at: 1),
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else {
            return nil
        }
        var bytes = Data(count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else {
                return false
            }
            context.setFillColor(
                CGColor(
                    srgbRed: Double(background.red) / 255, green: Double(background.green) / 255,
                    blue: Double(background.blue) / 255, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let box = page.getBoxRect(.mediaBox)
            guard box.width > 0, box.height > 0 else {
                return false
            }
            context.interpolationQuality = .high
            context.scaleBy(x: Double(width) / box.width, y: Double(height) / box.height)
            context.translateBy(x: -box.minX, y: -box.minY)
            context.drawPDFPage(page)
            return true
        }
        return drawn ? bytes : nil
    }

    // MARK: Units

    private func pixels(_ css: Double) -> Int {
        let value = (css * pixelsPerCSSPixel).rounded()
        guard value.isFinite else {
            return 0
        }
        return Int(max(0, min(value, Double(PaneLimits.maximumPagePixels))))
    }

    private func css(_ pixels: Int) -> Double {
        Double(pixels) / pixelsPerCSSPixel
    }

    private static func frame(for size: PaneSize) -> NSRect {
        NSRect(x: 0, y: 0, width: Double(size.pixelWidth) / size.scale, height: Double(size.pixelHeight) / size.scale)
    }

    private static func appearance(isDark: Bool) -> NSAppearance? {
        NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    /// `theme` with the pane's own rules after it: a narrow column's padding, no scroll bars.
    static func paneTheme(_ theme: Theme) -> Theme {
        guard !theme.stylesheet.hasSuffix(paneStylesheet) else {
            return theme
        }
        var pane = theme
        pane.stylesheet += "\n" + paneStylesheet
        return pane
    }

    /// A terminal pane is narrow and has its own scrolling: less padding, no scroll bars.
    static let paneStylesheet = """
        /* Rex pane (M8) */
        :root { scrollbar-width: none; }
        @media screen and (max-width: 720px) {
          .markdown-body { padding: 16px 20px; }
        }
        """
}

enum PaneRendererError: Error {
    case rasterizing
}
