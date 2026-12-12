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

/// Why a followed pane has no window over it (M8): what the pane's screen tells the reader.
enum PaneHiddenReason: Equatable, CaseIterable {
    /// `rex` isn't installed where Peep looks (Rex Server.app, the login shell's `PATH`).
    case rexNotFound
    /// `rex` runs, but the Rex server doesn't answer for the pane's session.
    case rexNotAnswering
    /// No Rex client on this Mac shows the pane (it's shown elsewhere, or nowhere).
    case notDisplayed
    /// No Rex window is on screen (minimized, hidden, on another Space, or Rex quit).
    case rexWindowNotOnScreen
    /// Another Rex tab (window of the session) is active.
    case inactiveTab
    /// Another pane is zoomed.
    case zoomed
    /// The pane's floating layer is minimized.
    case minimized
    /// Rex windows are on screen, but Peep can't tell which one shows the pane's session.
    case unmatchedWindow
    /// The pane's body is too small to show a page.
    case tooSmall
    /// The pane was closed in Rex.
    case closed

    /// The line the pane's screen shows: short and plain, with what to do when there's
    /// something to do.
    var message: String {
        switch self {
        case .rexNotFound:
            "Peep can’t find the rex command. Run peep rex doctor in a pane."
        case .rexNotAnswering:
            "Rex isn’t answering Peep. Run peep rex doctor in a pane."
        case .notDisplayed:
            "This pane isn’t shown on this Mac’s screen."
        case .rexWindowNotOnScreen:
            "This pane’s Rex window isn’t on screen."
        case .inactiveTab:
            "Another Rex tab is active."
        case .zoomed:
            "Another pane is zoomed."
        case .minimized:
            "This pane is minimized."
        case .unmatchedWindow:
            "Peep can’t tell which Rex window shows this pane. Click in it to show the page."
        case .tooSmall:
            "This pane is too small to show the page."
        case .closed:
            "This pane was closed in Rex."
        }
    }
}

/// A followed pane's state (M8): placed on screen, or hidden, with why when the reader can do
/// something about it (nil while the layout settles or the first answers from `rex` are out).
enum PanePlacementState: Equatable {
    case placed(PanePlacement)
    case hidden(PaneHiddenReason?)

    /// The placement, when placed.
    var placement: PanePlacement? {
        if case .placed(let placement) = self { placement } else { nil }
    }

    /// Why it's hidden, when it is and that's known.
    var reason: PaneHiddenReason? {
        if case .hidden(let reason) = self { reason } else { nil }
    }
}

/// Follows Rex panes and says where each one is (M8). `RexLayoutTracker` is the real one; tests
/// use a fake.
@MainActor
protocol PanePlacing: AnyObject {
    /// Starts following `pane`, whose terminal grid is `grid`. `onChange` gets the pane's state
    /// each time it changes: its placement, or hidden with a reason (its Rex window or tab
    /// isn't shown, `rex` isn't answering), or hidden with none (the layout is changing).
    func follow(_ pane: RexPaneID, grid: PaneGrid, onChange: @escaping @MainActor (PanePlacementState) -> Void)
    /// The pane's grid changed (`resize`).
    func update(_ pane: RexPaneID, grid: PaneGrid)
    /// Stops following `pane`; `onChange` isn't called again.
    func stopFollowing(_ pane: RexPaneID)
    /// The window laid over `pane` (`NSWindow.windowNumber`). While the pane is placed, the
    /// placing calls `onChange` again with the same state whenever that window is no longer
    /// above the pane's Rex window (Rex raised it), so the window orders itself back on top.
    func setOverlayWindow(_ number: Int, for pane: RexPaneID)
    /// The reader clicked `pane`'s overlay: make it Rex's focused block (and Rex the active
    /// app), as a click on the pane itself would, so keys reach the pane's `peep rex view`.
    func focus(_ pane: RexPaneID)
}

/// Never places a pane: until a tracker is wired in, and for tests that don't need one.
@MainActor
final class NoPanePlacing: PanePlacing {
    func follow(_ pane: RexPaneID, grid: PaneGrid, onChange: @escaping @MainActor (PanePlacementState) -> Void) {}
    func update(_ pane: RexPaneID, grid: PaneGrid) {}
    func stopFollowing(_ pane: RexPaneID) {}
    func setOverlayWindow(_ number: Int, for pane: RexPaneID) {}
    func focus(_ pane: RexPaneID) {}
}
