import Foundation
import PeepCore

/// The pane viewer's logic (#133): terminal events and app messages in, terminal output and
/// app messages out. No I/O: `PaneRunLoop` feeds it and carries out what it returns, so tests
/// drive it directly.
///
/// The page is drawn from tiles the app renders (`PaneConversation`): each tile is a kitty image
/// shown with a placement of the part that's on screen, so scrolling only moves placements. The
/// last row is a status line.
struct PaneViewer {
    /// What a call asks the run loop to do.
    struct Output: Equatable {
        /// Bytes for the terminal.
        var terminal = ""
        var messages: [PaneMessage] = []
        /// Tile memory the viewer won't hand to the terminal (a stale tile): unlink it.
        var unlink: [String] = []
        /// End the viewer.
        var quit: Quit?
    }

    enum Quit: Equatable {
        case normal
        /// With the message to print.
        case failure(String)
    }

    /// The pane's size: cells, and pixels of the whole text area.
    struct Geometry: Equatable {
        var rows: Int
        var columns: Int
        var pixelWidth: Int
        var pixelHeight: Int

        var cellHeight: Int { max(pixelHeight / max(rows, 1), 1) }
        var cellWidth: Int { max(pixelWidth / max(columns, 1), 1) }
        /// Pixels above the status line.
        var viewportHeight: Int { max(rows - 1, 1) * cellHeight }
        var isUsable: Bool { rows >= 2 && columns >= 1 && pixelWidth > 0 && pixelHeight > 0 }
    }

    enum Phase: Equatable {
        /// Waiting for the terminal's answers to the opening queries.
        case querying
        /// `open` sent, no page yet.
        case opening
        case showing
    }

    /// A tile the terminal holds.
    struct Tile: Equatable {
        var imageID: UInt32
        var generation: Int
        var height: Int
        var links: [PaneLink]
        /// Where it's placed now (`sourceTop`, `sourceHeight`, `row`, `offset`), or nil.
        var placement: [Int]?
    }

    static let resizeDelay = 0.08
    static let queryTimeout = 0.5
    static let escapeTimeout = 0.05
    /// Tiles kept beyond the ones on screen, each way.
    static let keptTiles = 4
    static let prefetchedTiles = 1

    let file: String
    let opener: String?
    let themeID: String?
    var geometry: Geometry
    let scale: Double

    private(set) var phase = Phase.querying
    private(set) var document: PaneDocument?
    /// The page pixel row at the top of the viewport.
    var top = 0
    var tiles: [Int: Tile] = [:]
    var requested: Set<Int> = []
    private var nextImageID: UInt32
    private var replies: [TerminalColorReply] = []
    private var isDark = true
    private var palette: TerminalPalette?
    /// Re-querying the terminal's colors (`r`, or an appearance change) after the first time.
    private var requerying = false
    private(set) var deadlines = Deadlines()
    var press: (left: Int, top: Int)?
    var hoveredURL: String?
    var statusMessage: String?
    var findInput: String?
    var findActive = false
    var showsHelp = false

    struct Deadlines: Equatable {
        var query: Double?
        var resize: Double?
        var escape: Double?

        var next: Double? { [query, resize, escape].compactMap(\.self).min() }
    }

    init(
        file: String, opener: String?, themeID: String?, geometry: Geometry, scale: Double,
        firstImageID: UInt32 = 1 << 24
    ) {
        self.file = file
        self.opener = opener
        self.themeID = themeID
        self.geometry = geometry
        self.scale = scale
        self.nextImageID = firstImageID
    }

    // MARK: Starting

    /// The opening output: the alternate screen, input modes, and the color and size queries.
    mutating func start(now: Double) -> Output {
        var output = Output()
        output.terminal = TerminalModes.enter + Self.queries + statusLine("Opening…")
        deadlines.query = now + Self.queryTimeout
        return output
    }

    /// Colors (OSC 10, 11, 4;0-15), the appearance, the cell size, then device attributes, whose
    /// answer says every other answer is in.
    static let queries: String = {
        var text = "\u{1B}]10;?\u{1B}\\\u{1B}]11;?\u{1B}\\"
        for index in 0..<16 {
            text += "\u{1B}]4;\(index);?\u{1B}\\"
        }
        return text + "\u{1B}[?996n\u{1B}[16t\u{1B}[c"
    }()

    /// The terminal has answered (or the wait ran out): open the document, or send the new colors.
    private mutating func repliesDone(_ output: inout Output) {
        deadlines.query = nil
        palette = TerminalPalette(replies: replies) ?? palette
        let reported = replies.compactMap { reply -> Bool? in
            if case .colorScheme(let dark) = reply { dark } else { nil }
        }
        isDark = reported.last ?? palette?.background.isDark ?? isDark
        replies.removeAll()
        let theme = PaneTheme(themeID: themeID, palette: themeID == nil ? palette : nil, isDark: isDark)
        if requerying {
            requerying = false
            output.messages.append(.theme(theme))
            return
        }
        guard geometry.isUsable else {
            output.quit = .failure("the pane is too small, or the terminal doesn't report its size in pixels")
            return
        }
        phase = .opening
        output.messages.append(.open(PaneOpen(file: file, size: paneSize, theme: theme, opener: opener)))
    }

    var paneSize: PaneSize {
        PaneSize(pixelWidth: geometry.pixelWidth, pixelHeight: geometry.viewportHeight, scale: scale)
    }

    // MARK: Events

    /// Time passed: fire whatever deadlines are due.
    mutating func tick(now: Double, parser: inout TerminalInputParser) -> Output {
        var output = Output()
        if let query = deadlines.query, now >= query {
            repliesDone(&output)
        }
        if let resize = deadlines.resize, now >= resize {
            deadlines.resize = nil
            if phase != .querying {
                output.messages.append(.resize(paneSize))
            }
        }
        if let escape = deadlines.escape, now >= escape {
            deadlines.escape = nil
            for event in parser.flush() {
                handle(event, now: now, into: &output)
            }
        }
        return output
    }

    /// Terminal input.
    mutating func receive(_ events: [TerminalEvent], pending: Bool, now: Double) -> Output {
        var output = Output()
        for event in events {
            handle(event, now: now, into: &output)
            if output.quit != nil {
                return output
            }
        }
        deadlines.escape = pending ? now + Self.escapeTimeout : nil
        return output
    }

    private mutating func handle(_ event: TerminalEvent, now: Double, into output: inout Output) {
        switch event {
        case .color(let reply):
            if deadlines.query != nil {
                replies.append(reply)
            } else if case .colorScheme = reply {
                // The terminal's appearance changed (mode 2031): its colors probably did too.
                requery(now: now, into: &output)
            }
        case .deviceAttributes:
            if deadlines.query != nil {
                repliesDone(&output)
            }
        case .cellSize(let height, let width):
            if geometry.pixelHeight == 0 || geometry.pixelWidth == 0 {
                geometry.pixelHeight = height * geometry.rows
                geometry.pixelWidth = width * geometry.columns
            }
        case .resize(let rows, let columns, let pixelHeight, let pixelWidth):
            resize(Geometry(rows: rows, columns: columns, pixelWidth: pixelWidth, pixelHeight: pixelHeight), now: now)
            output.terminal += "\u{1B}[2J" + redraw(forced: true)
        case .graphics(_, let message):
            if message != "OK" {
                statusMessage = "Graphics error: \(message)"
                output.terminal += statusLine()
            }
        case .key(let key):
            self.key(key, now: now, into: &output)
        case .mouse(let mouse):
            self.mouse(mouse, into: &output)
        }
    }

    /// Asks the terminal for its colors again; the answers go to the app as a `theme`.
    mutating func requery(now: Double, into output: inout Output) {
        guard deadlines.query == nil, phase != .querying else {
            return
        }
        requerying = true
        replies.removeAll()
        deadlines.query = now + Self.queryTimeout
        output.terminal += Self.queries
    }

    /// The pane changed size (`SIGWINCH` or mode 2048).
    mutating func resize(_ new: Geometry, now: Double) {
        guard new != geometry, new.isUsable else {
            return
        }
        geometry = new
        deadlines.resize = now + Self.resizeDelay
    }

    /// A message from the app.
    mutating func receive(_ message: PaneMessage) -> Output {
        var output = Output()
        switch message {
        case .document(let document):
            let isFirst = self.document == nil
            self.document = document
            phase = .showing
            requested.removeAll()
            top = clamped(document.top)
            if isFirst {
                output.terminal += "\u{1B}[2J"
            }
            // Tiles past the new page's end can't be updated: drop them.
            for (index, tile) in tiles where index * PaneConversation.tileHeight >= document.pixelHeight {
                output.terminal += KittyGraphics.delete(imageID: tile.imageID)
                tiles[index] = nil
            }
            output.terminal += redraw(forced: true)
            output.messages += requests()
        case .tile(let tile):
            guard let document, tile.generation == document.generation,
                tile.top % PaneConversation.tileHeight == 0
            else {
                output.unlink.append(tile.sharedMemoryName)
                break
            }
            let index = tile.top / PaneConversation.tileHeight
            let imageID = nextImageID
            nextImageID = nextImageID == UInt32.max ? 1 << 24 : nextImageID + 1
            output.terminal += KittyGraphics.transmit(
                imageID: imageID, width: tile.width, height: tile.height, sharedMemoryName: tile.sharedMemoryName)
            if let old = tiles[index] {
                output.terminal += KittyGraphics.delete(imageID: old.imageID)
            }
            tiles[index] = Tile(
                imageID: imageID, generation: tile.generation, height: tile.height, links: tile.links, placement: nil)
            output.terminal += redraw(forced: false)
        case .status(let text):
            statusMessage = text
            output.terminal += statusLine()
        case .failure(let text):
            if document == nil {
                output.quit = .failure(text)
            } else {
                statusMessage = text
                output.terminal += statusLine()
            }
        case .state, .open, .resize, .theme, .requestTiles, .click, .command, .queryState:
            break
        }
        return output
    }
}
