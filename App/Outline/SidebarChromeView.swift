import AppKit

/// The outline's view, drawn behind its content: the window's chrome surface, so the sidebar
/// lies flat on the window beside the page card. `DocumentWindowController.applyWindowChrome()`
/// sets the color.
final class SidebarChromeView: NSView {
    private let fill = NSBox()

    /// The sidebar's fill, the theme's chrome surface.
    var backgroundColor: NSColor {
        get { fill.fillColor }
        set { fill.fillColor = newValue }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        fill.boxType = .custom
        fill.borderWidth = 0
        fill.titlePosition = .noTitle
        fill.contentViewMargins = .zero
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)
        NSLayoutConstraint.activate([
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SidebarChromeView is created in code")
    }
}
