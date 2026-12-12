import Foundation

// The messages between `peep rex view` (the pane client, in a Rex terminal pane) and Peep.app
// (which shows the pane's document in a window laid over the pane), over a Unix socket (M8).
// Each message is a 4-byte big-endian length and that many bytes of JSON (`PaneFrame`). Both
// sides treat what they read as untrusted: `PaneFrameReader` refuses an oversized frame before
// buffering it, and every message is checked (`PaneMessage.validate()`) before it's returned.

/// A message between a pane client and the app.
public enum PaneMessage: Sendable, Equatable, Codable {
    // Client to app.

    /// Show `file` over the Rex block `rexBlock`. The first message of a connection.
    case open(PaneOpen)
    /// The pane's terminal grid changed (rows, columns, or cell size).
    case resize(PaneGrid)
    /// The terminal's colors or appearance changed, or the reader asked to refresh them.
    case theme(PaneTheme)
    /// A key the reader pressed in the pane.
    case command(PaneCommand)
    /// Ask for `state`: what this connection's pane shows.
    case queryState
    /// Ask for `panes`: every pane the app shows, on any connection (`peep rex open` finds the
    /// pane already showing a file with it, #134). A connection may send only this, then close.
    case listPanes

    // App to client.

    /// What the pane shows: sent after each page is shown (first render, a followed link, back
    /// or forward) and in answer to `queryState`.
    case state(PaneState)
    /// Whether the app's page covers the pane. While it doesn't (the pane's Rex window isn't on
    /// screen, or the app can't find where the pane is), the client's own screen shows.
    case overlay(PaneOverlay)
    /// A line for the client's status line (hovered link, find results, a blocked link), or nil
    /// to clear it.
    case status(String?)
    /// The pane can't show anything (unreadable file, an app error); the client shows it.
    case failure(String)
    /// The answer to `listPanes`: one entry per open pane, newest first, at most
    /// `PaneLimits.maximumPanes`.
    case panes([PaneSummary])
}

public struct PaneOpen: Sendable, Equatable, Codable {
    /// Absolute path of the Markdown file.
    public var file: String
    /// The Rex block the client runs in (`REX_BLOCK`), and its session (`REX_SESSION`): where
    /// the app lays its page.
    public var rexBlock: String
    public var rexSession: String
    public var grid: PaneGrid
    public var theme: PaneTheme
    /// The Rex block that asked for the pane (`peep rex open`'s caller), for `--replace`.
    public var opener: String?

    public init(
        file: String, rexBlock: String, rexSession: String, grid: PaneGrid, theme: PaneTheme, opener: String? = nil
    ) {
        self.file = file
        self.rexBlock = rexBlock
        self.rexSession = rexSession
        self.grid = grid
        self.theme = theme
        self.opener = opener
    }
}

/// The pane's terminal grid, as the client's terminal reports it. The app's page covers every
/// row but the last, which is the client's status line.
public struct PaneGrid: Sendable, Equatable, Codable {
    public var columns: Int
    public var rows: Int
    /// A cell's size in device pixels (`CSI 16t`), or 0 when the terminal didn't say.
    public var cellWidth: Int
    public var cellHeight: Int

    public init(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        self.columns = columns
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
    }
}

/// The pane's colors: a Peep theme by id (`--theme`), else the terminal's palette.
public struct PaneTheme: Sendable, Equatable, Codable {
    /// A theme id as `ThemeRegistry` takes it; nil for the terminal theme.
    public var themeID: String?
    /// The terminal's colors, when it reported them. Without one (and without `themeID`) the
    /// app uses the default theme.
    public var palette: TerminalPalette?
    /// The terminal's appearance (`CSI ? 997`), which picks a Peep theme's light or dark colors.
    public var isDark: Bool

    public init(themeID: String? = nil, palette: TerminalPalette? = nil, isDark: Bool) {
        self.themeID = themeID
        self.palette = palette
        self.isDark = isDark
    }
}

/// What a pane's keys ask the app for.
public enum PaneCommand: Sendable, Equatable, Codable {
    case scroll(PaneScroll)
    case back
    case forward
    case zoomIn
    case zoomOut
    case zoomReset
    case find(String)
    case findNext
    case findPrevious
    case endFind
    /// Copy the page's selection.
    case copy
    /// Open the file in a Peep window at the pane's reading position.
    case popOut
}

/// How far a scroll key moves the page.
public enum PaneScroll: String, Sendable, Equatable, Codable, CaseIterable {
    case lineDown
    case lineUp
    case halfPageDown
    case halfPageUp
    case pageDown
    case pageUp
    case top
    case bottom
}

/// What a pane shows, for the client's status line and `peep rex open`'s reuse rules.
public struct PaneState: Sendable, Equatable, Codable {
    public var file: String
    public var title: String
    /// When the pane opened, seconds since 1970; the newest pane wins a tie.
    public var openedAt: Double
    public var opener: String?

    public init(file: String, title: String, openedAt: Double, opener: String?) {
        self.file = file
        self.title = title
        self.openedAt = openedAt
        self.opener = opener
    }
}

/// One open pane, as `listPanes` lists it: where it is in Rex, what it shows, and who asked for
/// it (`peep rex open`'s reuse and `--replace` rules, #134).
public struct PaneSummary: Sendable, Equatable, Codable {
    public var rexBlock: String
    public var rexSession: String
    public var file: String
    /// When the pane opened, seconds since 1970.
    public var openedAt: Double
    /// The Rex block that asked for the pane (`PaneOpen.opener`).
    public var opener: String?

    public init(rexBlock: String, rexSession: String, file: String, openedAt: Double, opener: String?) {
        self.rexBlock = rexBlock
        self.rexSession = rexSession
        self.file = file
        self.openedAt = openedAt
        self.opener = opener
    }
}

/// Whether the app's page covers the pane.
public struct PaneOverlay: Sendable, Equatable, Codable {
    public var isShown: Bool
    /// Why it isn't shown, when the reader can do something about it (for the client's screen).
    public var reason: String?

    public init(isShown: Bool, reason: String? = nil) {
        self.isShown = isShown
        self.reason = reason
    }
}
