import AppKit

/// The window's split view (outline beside the page card), with a divider that takes no room
/// and draws nothing: the card's inset separates them. It drags by the card's border
/// (`ChromeSplitViewController`).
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

/// Puts the divider's grab area where the reader sees an edge. The divider itself is the outline
/// pane's edge, but the only visible line is the card's border, `DocumentCardViewController.inset`
/// to the right of it; AppKit's own grab area is centered on the divider and misses the border.
final class ChromeSplitViewController: NSSplitViewController {
    /// How far the grab area reaches into the card, past its border.
    static let cardOverlap: CGFloat = 4

    override func splitView(
        _ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        let rect = super.splitView(
            splitView, effectiveRect: proposedEffectiveRect, forDrawnRect: drawnRect, ofDividerAt: dividerIndex)
        guard splitViewItems.first?.isCollapsed == false else {
            return rect
        }
        return NSRect(
            x: drawnRect.minX, y: drawnRect.minY, width: DocumentCardViewController.inset + Self.cardOverlap,
            height: drawnRect.height)
    }
}
