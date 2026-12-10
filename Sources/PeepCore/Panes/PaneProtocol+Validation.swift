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
    public static let maximumLinksPerTile = 4096
    /// Pane and tile sizes in pixels, and the page's height.
    public static let maximumPanePixels = 16384
    public static let maximumPagePixels = 10_000_000
    public static let scales: ClosedRange<Double> = 1...4
    /// POSIX shared memory names: `PSHMNAMLEN` is 31 on macOS.
    public static let maximumSharedMemoryName = 31
}

extension PaneMessage {
    /// Throws when a field is outside `PaneLimits` or malformed.
    public func validate() throws {
        switch self {
        case .open(let open):
            try Check.path(open.file)
            try Check.size(open.size)
            try Check.theme(open.theme)
            try Check.optionalText(open.opener, limit: Check.blockIDLimit, "opener")
        case .resize(let size):
            try Check.size(size)
        case .theme(let theme):
            try Check.theme(theme)
        case .requestTiles(let request):
            try Check.generation(request.generation)
            try Check.range(request.top, 0...PaneLimits.maximumPagePixels, "top")
            try Check.range(request.bottom, request.top...PaneLimits.maximumPagePixels, "bottom")
        case .click(let point):
            try Check.generation(point.generation)
            try Check.range(point.left, 0...PaneLimits.maximumPanePixels, "left")
            try Check.range(point.top, 0...PaneLimits.maximumPagePixels, "top")
        case .command(let command):
            try Check.command(command)
        case .queryState:
            break
        case .document(let document):
            try Check.generation(document.generation)
            try Check.range(document.pixelWidth, 1...PaneLimits.maximumPanePixels, "pixelWidth")
            try Check.range(document.pixelHeight, 1...PaneLimits.maximumPagePixels, "pixelHeight")
            try Check.path(document.file)
            try Check.text(document.title, limit: PaneLimits.maximumText, "title")
            try Check.range(document.top, 0...PaneLimits.maximumPagePixels, "top")
        case .tile(let tile):
            try Check.tile(tile)
        case .state(let state):
            try Check.path(state.file)
            guard state.openedAt.isFinite, state.openedAt >= 0 else {
                throw PaneProtocolError("openedAt is not a time.")
            }
            try Check.optionalText(state.opener, limit: Check.blockIDLimit, "opener")
        case .status(let text):
            try Check.optionalText(text, limit: PaneLimits.maximumText, "status")
        case .failure(let text):
            try Check.text(text, limit: PaneLimits.maximumText, "failure")
        }
    }
}

private enum Check {
    static let blockIDLimit = 256

    static func range(_ value: Int, _ range: ClosedRange<Int>, _ name: String) throws {
        guard range.contains(value) else {
            throw PaneProtocolError("\(name) is out of range.")
        }
    }

    static func generation(_ value: Int) throws {
        try range(value, 0...Int(Int32.max), "generation")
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

    static func path(_ value: String) throws {
        try text(value, limit: PaneLimits.maximumPath, "file")
        guard value.hasPrefix("/") else {
            throw PaneProtocolError("file is not an absolute path.")
        }
    }

    static func size(_ size: PaneSize) throws {
        try range(size.pixelWidth, 1...PaneLimits.maximumPanePixels, "pixelWidth")
        try range(size.pixelHeight, 1...PaneLimits.maximumPanePixels, "pixelHeight")
        guard PaneLimits.scales.contains(size.scale) else {
            throw PaneProtocolError("scale is out of range.")
        }
    }

    static func theme(_ theme: PaneTheme) throws {
        try optionalText(theme.themeID, limit: blockIDLimit, "themeID")
    }

    static func command(_ command: PaneCommand) throws {
        switch command {
        case .popOut(let top), .scrolled(let top):
            try range(top, 0...PaneLimits.maximumPagePixels, "top")
        case .find(let query):
            try text(query, limit: PaneLimits.maximumFindQuery, "find")
        case .back, .forward, .zoomIn, .zoomOut, .zoomReset, .findNext, .findPrevious, .endFind:
            break
        }
    }

    static func tile(_ tile: PaneTile) throws {
        try generation(tile.generation)
        try range(tile.top, 0...PaneLimits.maximumPagePixels, "top")
        try range(tile.width, 1...PaneLimits.maximumPanePixels, "width")
        try range(tile.height, 1...PaneLimits.maximumPanePixels, "height")
        let name = tile.sharedMemoryName.utf8
        guard name.count >= 2, name.count <= PaneLimits.maximumSharedMemoryName, name.first == UInt8(ascii: "/"),
            name.dropFirst().allSatisfy(isNameByte)
        else {
            throw PaneProtocolError("sharedMemoryName is not a shared memory name.")
        }
        guard tile.links.count <= PaneLimits.maximumLinksPerTile else {
            throw PaneProtocolError("Too many links.")
        }
        for link in tile.links {
            try range(link.left, 0...PaneLimits.maximumPanePixels, "link left")
            try range(link.top, 0...PaneLimits.maximumPagePixels, "link top")
            try range(link.width, 0...PaneLimits.maximumPanePixels, "link width")
            try range(link.height, 0...PaneLimits.maximumPanePixels, "link height")
            try text(link.url, limit: PaneLimits.maximumText, "link url")
        }
    }

    /// Letters, digits, `.`, `_`, `-`.
    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "-"):
            true
        default:
            false
        }
    }
}
