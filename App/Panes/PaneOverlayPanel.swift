import AppKit

/// The window Peep lays over a Rex pane's body (M8): borderless, and never key or main, so Rex
/// stays the active app and keeps the keyboard (keys reach `peep rex view`, which sends them as
/// `PaneCommand`s).
///
/// It's a non-activating panel: a click in it doesn't activate Peep, and the page's web view
/// accepts the first mouse (`DocumentWebView.acceptsEveryFirstMouse`), so clicks, drags, and
/// selection work at once. Wheel and trackpad scrolling reach the window under the pointer
/// whether or not its app is active. Hover needs the web view's own always-active tracking area
/// (`DocumentWebView.tracksMouseWhileInactive`): WebKit's follows the key window only.
///
/// It joins every Space, stays out of the Window menu, window cycling, tabbing, and window
/// restoration, and has no shadow: it should look like part of the pane. Its content view clips
/// to the pane body's bottom corner radius.
@MainActor
final class PaneOverlayPanel: NSPanel {
    /// The view the panel's content (the page's web view) goes in.
    let container: PaneOverlayContainerView

    init(contentRect: NSRect) {
        container = PaneOverlayContainerView(frame: NSRect(origin: .zero, size: contentRect.size))
        super.init(
            contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = false
        level = .normal
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        isRestorable = false
        tabbingMode = .disallowed
        contentView = container
        setAccessibilityIdentifier("pane-overlay")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Called on each mouse button press in the panel, before the page gets it. The panel never
    /// becomes key, so Rex doesn't know its pane was clicked: the pane's session makes it Rex's
    /// focused block (`PanePlacing.focus(_:)`), so the keys typed next reach `peep rex view`.
    var onPointerDown: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if Self.isPointerDown(event.type) {
            onPointerDown?()
        }
        super.sendEvent(event)
    }

    static func isPointerDown(_ type: NSEvent.EventType) -> Bool {
        type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
    }

    /// The corner radius of the pane body's bottom corners, which the content is clipped to.
    var cornerRadius: CGFloat {
        get { container.layer?.cornerRadius ?? 0 }
        set {
            if container.layer?.cornerRadius != newValue {
                container.layer?.cornerRadius = newValue
            }
        }
    }

    /// Puts `view` in the panel, filling it.
    func setContent(_ view: NSView) {
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
    }
}

/// The overlay's content view: filled with the theme background (so nothing white shows before
/// the page paints) and clipped to rounded bottom corners, like the Rex pane body under it.
@MainActor
final class PaneOverlayContainerView: NSView {
    /// What shows until the page paints and around it: the theme background (a dynamic color,
    /// resolved for the panel's appearance).
    var fillColor: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        // A layer-backed view's layer isn't flipped: min Y is the bottom.
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PaneOverlayContainerView is created in code")
    }

    override var wantsUpdateLayer: Bool { true }

    /// Called with the view's effective appearance current, so the dynamic color resolves for it.
    override func updateLayer() {
        layer?.backgroundColor = fillColor.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
