import AppKit
import PeepCore

/// Where a Rex pane's body is on screen, for the window Peep lays over it (M8).
struct PanePlacement: Equatable {
    /// The part of the pane's body the page covers (every terminal row but the last), in
    /// screen coordinates (AppKit's: origin at the bottom left of the main screen), points.
    var frame: NSRect
    /// The Rex window the pane is in (`NSWindow.windowNumber` space): the overlay is ordered
    /// just above it.
    var rexWindowNumber: Int
    /// The corner radius of the pane's body at its bottom corners, in points.
    var cornerRadius: Double = 0
}

/// Follows Rex panes and says where each one is (M8). `RexLayoutTracker` is the real one; tests
/// use a fake.
@MainActor
protocol PanePlacing: AnyObject {
    /// Starts following `pane`, whose terminal grid is `grid`. `onChange` gets the placement
    /// each time it changes, and nil while the pane isn't on screen (its Rex window or tab is
    /// hidden, the layout is changing, or the pane can't be found).
    func follow(_ pane: RexPaneID, grid: PaneGrid, onChange: @escaping @MainActor (PanePlacement?) -> Void)
    /// The pane's grid changed (`resize`).
    func update(_ pane: RexPaneID, grid: PaneGrid)
    /// Stops following `pane`; `onChange` isn't called again.
    func stopFollowing(_ pane: RexPaneID)
    /// The window laid over `pane` (`NSWindow.windowNumber`). While the pane is placed, the
    /// placing calls `onChange` again with the same placement whenever that window is no longer
    /// above the pane's Rex window (Rex raised it), so the window orders itself back on top.
    func setOverlayWindow(_ number: Int, for pane: RexPaneID)
}

/// Never places a pane: until a tracker is wired in, and for tests that don't need one.
@MainActor
final class NoPanePlacing: PanePlacing {
    func follow(_ pane: RexPaneID, grid: PaneGrid, onChange: @escaping @MainActor (PanePlacement?) -> Void) {}
    func update(_ pane: RexPaneID, grid: PaneGrid) {}
    func stopFollowing(_ pane: RexPaneID) {}
    func setOverlayWindow(_ number: Int, for pane: RexPaneID) {}
}
