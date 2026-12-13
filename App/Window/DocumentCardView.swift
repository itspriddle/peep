import AppKit

/// The page card: the document (`DocumentView`) on a rounded sheet with a 1 pt outline, inset
/// from the window's edges, so the window's chrome surface shows around it.
/// `DocumentWindowController.applyWindowChrome()` sets the colors.
@MainActor
final class DocumentCardViewController: NSViewController {
    /// The space between the card and the window's edges (or the outline sidebar).
    static let inset: CGFloat = 8

    let content: NSViewController
    let card = DocumentCardView()

    init(content: NSViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DocumentCardViewController is created in code")
    }

    override func loadView() {
        let view = NSView()
        addChild(content)
        card.translatesAutoresizingMaskIntoConstraints = false
        content.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)
        card.addSubview(content.view, positioned: .below, relativeTo: nil)
        let inset = Self.inset
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: view.topAnchor, constant: inset),
            card.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -inset),
            card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset),
            card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset),
            content.view.topAnchor.constraint(equalTo: card.topAnchor),
            content.view.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            content.view.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            content.view.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        self.view = view
    }
}

/// The card itself: clips its content to rounded corners and draws its outline above it (a
/// layer's border is composited over its sublayers, the web view's included). Its top band,
/// under the window's transparent titlebar, shows the window's title (the system's is hidden),
/// level with the window buttons and clear of them.
@MainActor
final class DocumentCardView: NSView {
    static let cornerRadius: CGFloat = 12
    /// The space between the title and the window buttons or the card's leading edge.
    static let titleSpacing: CGFloat = 14

    /// The card's fill, the theme's page background (seen before the page paints).
    var backgroundColor: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    /// The card's outline, the theme's chrome border.
    var borderColor: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    /// The window's title, shown in the card's top band.
    var title: String {
        get { titleLabel.stringValue }
        set {
            titleLabel.stringValue = newValue
            needsLayout = true
        }
    }

    /// Drawn under the titlebar, which takes its clicks (drag, double-click to zoom). The window's
    /// own title is what accessibility and the Window menu use.
    let titleLabel = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        titleLabel.font = .titleBarFont(ofSize: 0)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setAccessibilityElement(false)
        addSubview(titleLabel)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DocumentCardView is created in code")
    }

    override var wantsUpdateLayer: Bool { true }

    /// Resolves the (dynamic) colors in the view's appearance: `CGColor`s don't follow it.
    override func updateLayer() {
        guard let layer else {
            return
        }
        layer.cornerRadius = Self.cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 1
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = backgroundColor.cgColor
            layer.borderColor = borderColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        layoutTitle()
    }

    /// Centers the title on the window buttons, after them when they overlap the card (the
    /// outline is hidden). Hidden in full screen, where the titlebar isn't over the card.
    private func layoutTitle() {
        guard let window, !window.styleMask.contains(.fullScreen),
            let close = window.standardWindowButton(.closeButton),
            let zoom = window.standardWindowButton(.zoomButton)
        else {
            titleLabel.isHidden = true
            return
        }
        titleLabel.isHidden = false
        let buttons = convert(close.convert(close.bounds, to: nil), from: nil)
        let zoomFrame = convert(zoom.convert(zoom.bounds, to: nil), from: nil)
        let leading = zoomFrame.maxX > 0 ? zoomFrame.maxX + Self.titleSpacing : Self.titleSpacing
        let size = titleLabel.cell?.cellSize ?? titleLabel.intrinsicContentSize
        let height = size.height
        let width = max(0, min(size.width.rounded(.up), bounds.width - leading - Self.titleSpacing))
        titleLabel.frame = NSRect(x: leading, y: (buttons.midY - height / 2).rounded(), width: width, height: height)
    }
}
