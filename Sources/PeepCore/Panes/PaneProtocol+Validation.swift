import Foundation

/// A message that breaks the protocol's rules.
public struct PaneProtocolError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// The protocol's bounds. Every message is checked against them after decoding.
public enum PaneLimits {
    /// The largest frame either side reads.
    public static let maximumFrame = 1 << 20
    /// Paths, titles, URLs, and status lines (UTF-8 bytes).
    public static let maximumPath = 4096
    public static let maximumText = 8192
    public static let maximumFindQuery = 1024
    /// A terminal grid's rows and columns, and a cell's size in pixels.
    public static let gridCells: ClosedRange<Int> = 1...4096
    public static let cellPixels: ClosedRange<Int> = 0...1024
    /// The most entries a `panes` answer lists.
    public static let maximumPanes = 256
}

extension PaneMessage {
    /// Throws when a field is outside `PaneLimits` or malformed.
    public func validate() throws {
        switch self {
        case .open(let open):
            try Check.path(open.file)
            try Check.rexID(open.rexBlock, kind: "block")
            try Check.rexID(open.rexSession, kind: "session")
            try Check.grid(open.grid)
            try Check.theme(open.theme)
            if let opener = open.opener {
                try Check.rexID(opener, kind: "block")
            }
        case .resize(let grid):
            try Check.grid(grid)
        case .theme(let theme):
            try Check.theme(theme)
        case .command(let command):
            try Check.command(command)
        case .queryState, .listPanes:
            break
        case .state(let state):
            try Check.path(state.file)
            try Check.text(state.title, limit: PaneLimits.maximumText, "title")
            try Check.time(state.openedAt)
            if let opener = state.opener {
                try Check.rexID(opener, kind: "block")
            }
        case .panes(let panes):
            guard panes.count <= PaneLimits.maximumPanes else {
                throw PaneProtocolError("Too many panes.")
            }
            for pane in panes {
                try Check.rexID(pane.rexBlock, kind: "block")
                try Check.rexID(pane.rexSession, kind: "session")
                try Check.path(pane.file)
                try Check.time(pane.openedAt)
                if let opener = pane.opener {
                    try Check.rexID(opener, kind: "block")
                }
            }
        case .overlay(let overlay):
            try Check.optionalText(overlay.reason, limit: PaneLimits.maximumText, "reason")
        case .status(let text):
            try Check.optionalText(text, limit: PaneLimits.maximumText, "status")
        case .failure(let text):
            try Check.text(text, limit: PaneLimits.maximumText, "failure")
        }
    }
}

private enum Check {
    static let themeIDLimit = 256

    static func range(_ value: Int, _ range: ClosedRange<Int>, _ name: String) throws {
        guard range.contains(value) else {
            throw PaneProtocolError("\(name) is out of range.")
        }
    }

    static func text(_ value: String, limit: Int, _ name: String) throws {
        guard value.utf8.count <= limit, !value.utf8.contains(0) else {
            throw PaneProtocolError("\(name) is too long or contains NUL.")
        }
    }

    static func optionalText(_ value: String?, limit: Int, _ name: String) throws {
        if let value {
            try text(value, limit: limit, name)
        }
    }

    static func time(_ value: Double) throws {
        guard value.isFinite, value >= 0 else {
            throw PaneProtocolError("openedAt is not a time.")
        }
    }

    static func path(_ value: String) throws {
        try text(value, limit: PaneLimits.maximumPath, "file")
        guard value.hasPrefix("/") else {
            throw PaneProtocolError("file is not an absolute path.")
        }
    }

    /// A Rex id: `kind:` and a UUID's letters, digits, and dashes.
    static func rexID(_ value: String, kind: String) throws {
        let prefix = kind + ":"
        let rest = value.utf8.dropFirst(prefix.utf8.count)
        guard value.hasPrefix(prefix), (1...64).contains(rest.count), rest.allSatisfy(isIDByte) else {
            throw PaneProtocolError("\(kind) is not a Rex \(kind) id.")
        }
    }

    static func grid(_ grid: PaneGrid) throws {
        try range(grid.columns, PaneLimits.gridCells, "columns")
        try range(grid.rows, PaneLimits.gridCells, "rows")
        try range(grid.cellWidth, PaneLimits.cellPixels, "cellWidth")
        try range(grid.cellHeight, PaneLimits.cellPixels, "cellHeight")
    }

    static func theme(_ theme: PaneTheme) throws {
        try optionalText(theme.themeID, limit: themeIDLimit, "themeID")
    }

    static func command(_ command: PaneCommand) throws {
        switch command {
        case .find(let query):
            try text(query, limit: PaneLimits.maximumFindQuery, "find")
        case .scroll, .back, .forward, .zoomIn, .zoomOut, .zoomReset, .findNext, .findPrevious, .endFind, .copy,
            .popOut:
            break
        }
    }

    /// Lowercase and uppercase hex letters, digits, `-`.
    private static func isIDByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "f"), UInt8(ascii: "A")...UInt8(ascii: "F"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"):
            true
        default:
            false
        }
    }
}
