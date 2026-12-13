import AppKit

/// The window's split view (outline beside the page card), with a divider that takes no room
/// and draws nothing: the card's inset separates them. AppKit still lets it drag.
final class ChromeSplitView: NSSplitView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        isVertical = true
        dividerStyle = .thin
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ChromeSplitView is created in code")
    }

    override var dividerColor: NSColor { .clear }

    override var dividerThickness: CGFloat { 0 }
}
