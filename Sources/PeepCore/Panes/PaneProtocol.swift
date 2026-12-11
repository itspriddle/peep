import Foundation

// The messages between `peep rex view` (the pane client, in a Rex terminal pane) and Peep.app
// (which renders the pane's document), over a Unix socket (M8, #131). Each message is a 4-byte
// big-endian length and that many bytes of JSON (`PaneFrame`). Both sides treat what they read
// as untrusted: `PaneFrameReader` refuses an oversized frame before buffering it, and every
// message is checked (`PaneMessage.validate()`) before it's returned.

/// A message between a pane client and the app.
public enum PaneMessage: Sendable, Equatable, Codable {
    // Client to app.

    /// Show `file` in a pane of `size`, in `theme`. The first message of a connection.
    case open(PaneOpen)
    /// The pane changed size; the app lays the page out again and sends a new `document`.
    case resize(PaneSize)
    /// The terminal's colors or appearance changed, or the reader asked to refresh them.
    case theme(PaneTheme)
    /// Draw the page's pixel rows `top..<bottom` of document `generation` as tiles.
    case requestTiles(PaneTileRequest)
    /// A click at a point of the page (pixels, page coordinates).
    case click(PanePoint)
    case command(PaneCommand)
    /// Ask for `state` (used by `peep rex open` to find the pane showing a file).
    case queryState

    // App to client.

    /// The page changed (first render, reload, resize, zoom, theme, link followed): tiles of
    /// older generations are stale.
    case document(PaneDocument)
    case tile(PaneTile)
    case state(PaneState)
    /// A line for the client's status bar (find results, a blocked link), or nil to clear it.
    case status(String?)
    /// The pane can't show anything (unreadable file, an app error); the client shows it.
    case failure(String)
}

public struct PaneOpen: Sendable, Equatable, Codable {
    /// Absolute path of the Markdown file.
    public var file: String
    public var size: PaneSize
    public var theme: PaneTheme
    /// The Rex block that asked for the pane (`peep rex open`'s caller), for `--replace`.
    public var opener: String?

    public init(file: String, size: PaneSize, theme: PaneTheme, opener: String? = nil) {
        self.file = file
        self.size = size
        self.theme = theme
        self.opener = opener
    }
}

/// The pane's drawing area: the terminal's pixels, less the client's status line.
public struct PaneSize: Sendable, Equatable, Codable {
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// Device pixels per CSS pixel (2 on a Retina display), so text is as large as in a window.
    public var scale: Double

    public init(pixelWidth: Int, pixelHeight: Int, scale: Double) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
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

public struct PaneTileRequest: Sendable, Equatable, Codable {
    public var generation: Int
    /// Pixel rows of the page, `top..<bottom`.
    public var top: Int
    public var bottom: Int

    public init(generation: Int, top: Int, bottom: Int) {
        self.generation = generation
        self.top = top
        self.bottom = bottom
    }
}

public struct PanePoint: Sendable, Equatable, Codable {
    public var generation: Int
    /// Page pixels from the page's left and top edges.
    public var left: Int
    public var top: Int

    public init(generation: Int, left: Int, top: Int) {
        self.generation = generation
        self.left = left
        self.top = top
    }
}

/// What a pane's keys ask the app for.
public enum PaneCommand: Sendable, Equatable, Codable {
    case back
    case forward
    case zoomIn
    case zoomOut
    case zoomReset
    /// Open the file in a Peep window, at the pane's reading position (a page pixel row).
    case popOut(top: Int)
    case find(String)
    case findNext
    case findPrevious
    case endFind
    /// The client scrolled: its view's top is now page pixel row `top`. Clients send it after
    /// scrolling settles, so a live reload keeps the reading position and find searches from
    /// it; the app sends no `document` for it.
    case scrolled(top: Int)
}

public struct PaneDocument: Sendable, Equatable, Codable {
    /// Increases with every new page; tiles and clicks name the generation they belong to.
    public var generation: Int
    /// The page's size in pixels (the width is the pane's).
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// The file shown (a followed link changes it) and its title.
    public var file: String
    public var title: String
    /// Where the client should scroll to (a page pixel row): the kept reading position after a
    /// reload or resize, an anchor's position, 0 for a new file.
    public var top: Int

    public init(generation: Int, pixelWidth: Int, pixelHeight: Int, file: String, title: String, top: Int) {
        self.generation = generation
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.file = file
        self.title = title
        self.top = top
    }
}

/// A drawn part of the page, in a POSIX shared memory object the client passes to the terminal
/// by name (kitty graphics, `t=s`); the terminal unlinks it after reading.
public struct PaneTile: Sendable, Equatable, Codable {
    public var generation: Int
    /// Page pixel row of the tile's top, and its size; 32-bit RGBA, `width * height * 4` bytes.
    public var top: Int
    public var width: Int
    public var height: Int
    public var sharedMemoryName: String
    /// The links in the tile, for hover and the pointer shape (clicks still go to the app).
    public var links: [PaneLink]

    public init(generation: Int, top: Int, width: Int, height: Int, sharedMemoryName: String, links: [PaneLink]) {
        self.generation = generation
        self.top = top
        self.width = width
        self.height = height
        self.sharedMemoryName = sharedMemoryName
        self.links = links
    }
}

/// A link's box on the page, in page pixels.
public struct PaneLink: Sendable, Equatable, Codable {
    public var left: Int
    public var top: Int
    public var width: Int
    public var height: Int
    /// What the status line shows on hover (`CopyableLink`'s form, never a `peep-doc:` URL).
    public var url: String

    public init(left: Int, top: Int, width: Int, height: Int, url: String) {
        self.left = left
        self.top = top
        self.width = width
        self.height = height
        self.url = url
    }
}

/// What a pane shows, for `peep rex open`'s reuse rules.
public struct PaneState: Sendable, Equatable, Codable {
    public var file: String
    /// When the pane opened, seconds since 1970; the newest pane wins a tie.
    public var openedAt: Double
    public var opener: String?

    public init(file: String, openedAt: Double, opener: String?) {
        self.file = file
        self.openedAt = openedAt
        self.opener = opener
    }
}
