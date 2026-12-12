import Foundation
import PeepCore

/// Where `peep rex open` shows a file (#134), worked out from the caller's Rex window and the
/// panes the app lists. Pure: no `rex`, no app.
enum RexOpenTarget {
    /// `peep rex open`'s flags.
    enum Mode: Sendable, Equatable {
        /// Focus a pane in the caller's window that already shows the file, else split.
        case reuse
        /// Always split (`--new`).
        case new
        /// Show the file in the newest pane opened from the caller (`--replace`), else split.
        case replace
    }

    enum Action: Sendable, Equatable {
        /// A pane already shows the file: focus it.
        case focus(RexPaneID)
        /// Split `caller` right and show the file there.
        case split(caller: RexPaneID)
        /// Put a new pane in `pane`'s place (split it, then close it), opened from `caller`.
        case replace(RexPaneID, caller: RexPaneID)
        /// No caller: a new Rex window.
        case newWindow
    }

    /// What to do for `file` (an absolute path) from `caller`, given its session's layout
    /// (`view`, nil when `rex` didn't say) and the app's panes.
    static func action(
        file: String, mode: Mode, caller: RexPaneID?, view: RexSessionView?, panes: [PaneSummary]
    ) -> Action {
        guard let caller else {
            return .newWindow
        }
        let windowBlocks = view?.window(containing: caller.block)?.blockIDs ?? []
        // The caller's window's panes, newest first; never the caller itself.
        let nearby =
            panes
            .filter { $0.rexSession == caller.session && $0.rexBlock != caller.block }
            .sorted { $0.openedAt > $1.openedAt }
        let sameFile = { (pane: PaneSummary) in isSameFile(pane.file, file) }
        switch mode {
        case .new:
            return .split(caller: caller)
        case .replace:
            guard let newest = nearby.first(where: { $0.opener == caller.block }) else {
                return .split(caller: caller)
            }
            let pane = RexPaneID(block: newest.rexBlock, session: newest.rexSession)
            return sameFile(newest) ? .focus(pane) : .replace(pane, caller: caller)
        case .reuse:
            guard let shown = nearby.first(where: { windowBlocks.contains($0.rexBlock) && sameFile($0) }) else {
                return .split(caller: caller)
            }
            return .focus(RexPaneID(block: shown.rexBlock, session: shown.rexSession))
        }
    }

    /// Whether two absolute paths name the same file (resolving links and `..`).
    static func isSameFile(_ lhs: String, _ rhs: String) -> Bool {
        func normalized(_ path: String) -> String {
            URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        }
        return lhs == rhs || normalized(lhs) == normalized(rhs)
    }

    // MARK: Commands

    /// The label every Peep pane gets.
    static let label = "peep"
    /// The new pane's share of the split, in percent.
    static let ratio = 45

    /// `rex split`: a pane right of `anchor` running `helper rex view --opener OPENER FILE`,
    /// without taking focus. Through the login shell (never `--shell=none`: a command started
    /// that way gets no `REX_*` variables, and `peep rex view` needs `REX_BLOCK`).
    static func splitArguments(anchor: RexPaneID, opener: String, helper: String, file: String) -> [String] {
        [
            "split", "-s", anchor.session, "-b", anchor.block, "--split", "right", "--ratio", String(ratio),
            "--focus=false", "--label", label, "--cwd", folder(of: file), "--json", "--",
        ] + viewCommand(helper: helper, file: file, opener: opener)
    }

    /// `rex run`: a pane in a new window of the default session (no caller to split).
    static func newWindowArguments(helper: String, file: String) -> [String] {
        ["run", "--label", label, "--cwd", folder(of: file), "--json", "--"]
            + viewCommand(helper: helper, file: file, opener: nil)
    }

    /// `rex focus`: brings `pane` forward (its window becomes the session's active one).
    static func focusArguments(_ pane: RexPaneID) -> [String] {
        ["focus", "-s", pane.session, pane.block]
    }

    /// `rex block close`: ends `pane` (its `peep rex view` exits, and the app closes its page).
    static func closeArguments(_ pane: RexPaneID) -> [String] {
        ["block", "close", "-s", pane.session, pane.block]
    }

    private static func viewCommand(helper: String, file: String, opener: String?) -> [String] {
        [helper, "rex", "view"] + (opener.map { ["--opener", $0] } ?? []) + [file]
    }

    private static func folder(of file: String) -> String {
        URL(filePath: file).deletingLastPathComponent().path(percentEncoded: false)
    }
}
