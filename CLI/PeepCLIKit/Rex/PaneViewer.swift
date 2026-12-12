import Foundation
import PeepCore

/// The pane viewer's logic (#133): terminal events and app messages in, terminal output and
/// app messages out. No I/O: `PaneRunLoop` feeds it and carries out what it returns, so tests
/// drive it directly.
///
/// The app lays its own window with the page over the pane (`PaneConversation`), so the viewer
/// only forwards keys and draws the last row, a status line, and its own screen underneath (shown
/// while the app's window isn't).
struct PaneViewer {
    /// What a call asks the run loop to do.
    struct Output: Equatable {
        /// Bytes for the terminal.
        var terminal = ""
        var messages: [PaneMessage] = []
        /// End the viewer.
        var quit: Quit?
    }

    enum Quit: Equatable {
        case normal
        /// With the message to print.
        case failure(String)
    }

    /// The pane's size: cells, and pixels of the whole text area (0 when the terminal doesn't say).
    struct Geometry: Equatable {
        var rows: Int
        var columns: Int
        var pixelWidth: Int
        var pixelHeight: Int

        var isUsable: Bool { rows >= 2 && columns >= 1 }

        /// The grid as the app takes it.
        var grid: PaneGrid {
            PaneGrid(
                columns: min(columns, PaneLimits.gridCells.upperBound),
                rows: min(rows, PaneLimits.gridCells.upperBound),
                cellWidth: min(pixelWidth / max(columns, 1), PaneLimits.cellPixels.upperBound),
                cellHeight: min(pixelHeight / max(rows, 1), PaneLimits.cellPixels.upperBound))
        }
    }

    enum Phase: Equatable {
        /// Waiting for the terminal's answers to the opening queries.
        case querying
        /// `open` sent, no page yet.
        case opening
        case showing
    }

    static let resizeDelay = 0.08
    static let queryTimeout = 0.5
    static let escapeTimeout = 0.05

    let file: String
    let pane: RexPaneID
    let opener: String?
    let themeID: String?
    var geometry: Geometry

    private(set) var phase = Phase.querying
    /// What the pane shows, from the app's last `state`.
    private(set) var state: PaneState?
    /// Whether the app's window covers the pane, and why not when it doesn't.
    private(set) var overlay = PaneOverlay(isShown: false)
    private var replies: [TerminalColorReply] = []
    private var isDark = true
    private var palette: TerminalPalette?
    /// Re-querying the terminal's colors (`r`, or an appearance change) after the first time.
    private var requerying = false
    var deadlines = Deadlines()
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

    init(file: String, pane: RexPaneID, opener: String?, themeID: String?, geometry: Geometry) {
        self.file = file
        self.pane = pane
        self.opener = opener
        self.themeID = themeID
        self.geometry = geometry
    }

    // MARK: Starting

    /// The opening output: the alternate screen, input modes, and the color and size queries.
    mutating func start(now: Double) -> Output {
        var output = Output()
        output.terminal = TerminalModes.enter + Self.queries + screen()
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
            output.quit = .failure("the pane is too small")
            return
        }
        phase = .opening
        output.messages.append(
            .open(
                PaneOpen(
                    file: file, rexBlock: pane.block, rexSession: pane.session, grid: geometry.grid, theme: theme,
                    opener: opener)))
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
                output.messages.append(.resize(geometry.grid))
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
            output.terminal += screen()
        case .key(let key):
            self.key(key, now: now, into: &output)
        case .graphics, .mouse:
            break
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
        case .state(let state):
            self.state = state
            phase = .showing
            output.terminal += statusLine()
        case .overlay(let overlay):
            self.overlay = overlay
            output.terminal += screen()
        case .status(let text):
            statusMessage = text
            output.terminal += statusLine()
        case .failure(let text):
            if state == nil {
                output.quit = .failure(text)
            } else {
                statusMessage = text
                output.terminal += statusLine()
            }
        case .open, .resize, .theme, .command, .queryState:
            break
        }
        return output
    }
}
