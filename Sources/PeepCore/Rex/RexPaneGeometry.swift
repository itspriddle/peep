import CoreGraphics
import Foundation

/// Where a Rex pane's body is on screen (M8): its window's bounds, its rectangle in the layout,
/// and Rex's chrome give the body; the pane's terminal grid gives the part the overlay covers.
public enum RexPaneGeometry {
    /// A body smaller than this either way isn't covered.
    public static let minimumSide = 20.0

    /// The pane's body (below its header) in the same coordinates as `window` (Core Graphics':
    /// origin at the top left of the main screen, points), and its corner radius.
    public static func body(
        of rect: CGRect, floating: Bool, in window: CGRect, insets: RexChromeInsets
    ) -> (body: CGRect, cornerRadius: Double) {
        let area =
            floating
            ? CGRect(
                x: window.minX + insets.floatingLeft, y: window.minY + insets.floatingTop,
                width: window.width - insets.floatingLeft - insets.floatingRight,
                height: window.height - insets.floatingTop)
            : CGRect(
                x: window.minX + insets.left, y: window.minY + insets.top,
                width: window.width - insets.left - insets.right, height: window.height - insets.top - insets.bottom)
        var card = CGRect(
            x: area.minX + rect.minX * area.width, y: area.minY + rect.minY * area.height,
            width: rect.width * area.width, height: rect.height * area.height)
        let header: Double
        let radius: Double
        if floating {
            card = card.insetBy(dx: insets.floatingInset, dy: insets.floatingInset)
            header = insets.floatingHeader
            radius = insets.floatingRadius
        } else {
            // Half the gap on each side that meets another pane, none at the area's edges.
            let half = insets.gap / 2
            let epsilon = 0.001
            if rect.minX > epsilon {
                card.origin.x += half
                card.size.width -= half
            }
            if rect.maxX < 1 - epsilon {
                card.size.width -= half
            }
            if rect.minY > epsilon {
                card.origin.y += half
                card.size.height -= half
            }
            if rect.maxY < 1 - epsilon {
                card.size.height -= half
            }
            header = insets.header
            radius = insets.radius
        }
        let body = CGRect(x: card.minX, y: card.minY + header, width: card.width, height: card.height - header)
        return (body.standardized, radius)
    }

    /// The overlay's frame in AppKit's screen coordinates (origin at the bottom left of the main
    /// screen, `primaryScreenHeight` tall), or nil when the body is too small. With cell sizes,
    /// it's the grid's size in points (device pixels over `scale`) less the last row, from the
    /// body's top left; without them, the body less one row's worth of its height. A grid that
    /// doesn't fit the body (more than a cell over: it's another Rex client's, the one that owns
    /// the block) sizes nothing but the row: the body less one cell. Either way it stays within
    /// the body, rounded inward to whole points.
    public static func overlayFrame(
        body: CGRect, grid: PaneGrid, scale: Double, primaryScreenHeight: Double
    ) -> CGRect? {
        guard body.width >= minimumSide, body.height >= minimumSide, grid.rows > 1, grid.columns > 0 else {
            return nil
        }
        let left = body.minX.rounded(.up)
        let top = body.minY.rounded(.up)
        var right = body.maxX.rounded(.down)
        var bottom = body.maxY.rounded(.down)
        if grid.cellWidth > 0, grid.cellHeight > 0, scale > 0 {
            let cellWidth = Double(grid.cellWidth) / scale
            let cellHeight = Double(grid.cellHeight) / scale
            let width = Double(grid.columns) * cellWidth
            let height = Double(grid.rows - 1) * cellHeight
            if width > body.width + cellWidth || height > body.height + cellHeight {
                bottom = min(bottom, (body.maxY - cellHeight).rounded(.down))
            } else {
                right = min(right, (body.minX + width).rounded(.down))
                bottom = min(bottom, (body.minY + height).rounded(.down))
            }
        } else {
            let row = body.height / Double(grid.rows)
            bottom = min(bottom, (body.maxY - row).rounded(.down))
        }
        guard right - left >= minimumSide, bottom - top >= minimumSide else {
            return nil
        }
        return CGRect(x: left, y: primaryScreenHeight - bottom, width: right - left, height: bottom - top)
    }

    /// How far a grid's size (device pixels over `scale`) is from a body's, in points: the window
    /// matching's score.
    public static func mismatch(of grid: PaneGrid, scale: Double, with body: CGRect) -> Double? {
        guard grid.cellWidth > 0, grid.cellHeight > 0, scale > 0 else {
            return nil
        }
        let width = Double(grid.columns * grid.cellWidth) / scale
        let height = Double(grid.rows * grid.cellHeight) / scale
        return abs(body.width - width) + abs(body.height - height)
    }
}
