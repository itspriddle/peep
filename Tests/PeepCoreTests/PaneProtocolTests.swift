import Foundation
import Testing

@testable import PeepCore

@Suite("Pane protocol")
struct PaneProtocolTests {
    static let size = PaneSize(pixelWidth: 784, pixelHeight: 1254, scale: 2)
    static let theme = PaneTheme(palette: TerminalThemeTests.solarizedDark, isDark: true)
    static let tile = PaneTile(
        generation: 3, top: 1024, width: 784, height: 1024, sharedMemoryName: "/peep123-7",
        links: [PaneLink(left: 90, top: 1100, width: 200, height: 40, url: "https://peep.now/")])

    static let messages: [PaneMessage] = [
        .open(PaneOpen(file: "/Users/me/README.md", size: size, theme: theme, opener: "block:01a2")),
        .open(PaneOpen(file: "/tmp/a.md", size: size, theme: PaneTheme(themeID: "serif", isDark: false))),
        .resize(size),
        .theme(theme),
        .requestTiles(PaneTileRequest(generation: 3, top: 0, bottom: 2048)),
        .click(PanePoint(generation: 3, left: 100, top: 1120)),
        .command(.back), .command(.forward), .command(.zoomIn), .command(.zoomOut), .command(.zoomReset),
        .command(.popOut(top: 4096)), .command(.find("needle")), .command(.findNext), .command(.findPrevious),
        .command(.endFind), .command(.scrolled(top: 2048)),
        .queryState,
        .document(
            PaneDocument(
                generation: 3, pixelWidth: 784, pixelHeight: 26890, file: "/Users/me/README.md", title: "Peep",
                top: 0)),
        .tile(tile),
        .state(PaneState(file: "/Users/me/README.md", openedAt: 1_765_000_000.5, opener: nil)),
        .status("3 of 12"), .status(nil),
        .failure("The file couldn't be read."),
    ]

    @Test("every message round-trips through a frame")
    func roundTrip() throws {
        var reader = PaneFrameReader()
        var data = Data()
        for message in Self.messages {
            data.append(try PaneFrame.encode(message))
        }
        #expect(try reader.read(data) == Self.messages)
    }

    @Test("frames split anywhere are reassembled")
    func pieces() throws {
        let data = try Self.messages.reduce(into: Data()) { $0.append(try PaneFrame.encode($1)) }
        var reader = PaneFrameReader()
        var read: [PaneMessage] = []
        for byte in data {
            read += try reader.read(Data([byte]))
        }
        #expect(read == Self.messages)
    }

    @Test("the length is 4 bytes, big-endian")
    func framing() throws {
        let frame = try PaneFrame.encode(.queryState)
        let length = frame.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        #expect(length == frame.count - 4)
    }

    @Test("refuses an oversized frame from its length alone")
    func oversized() {
        var reader = PaneFrameReader()
        let length = UInt32(PaneLimits.maximumFrame + 1).bigEndian
        let header = withUnsafeBytes(of: length) { Data($0) }
        #expect(throws: PaneProtocolError.self) { try reader.read(header) }
        var huge = PaneFrameReader()
        #expect(throws: PaneProtocolError.self) { try huge.read(Data([0xFF, 0xFF, 0xFF, 0xFF])) }
    }

    @Test(
        "refuses JSON that isn't a message",
        arguments: [
            "not json", "{}", #"{"launch":{}}"#, #"{"queryState":{}, "status":{}}"#, "[]", "null",
            #"{"command":{"_0":{"delete":{}}}}"#,
        ])
    func undecodable(_ json: String) {
        var reader = PaneFrameReader()
        let body = Data(json.utf8)
        var frame = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        frame.append(body)
        #expect(throws: PaneProtocolError.self) { try reader.read(frame) }
    }

    static let invalid: [(String, PaneMessage)] = {
        let long = String(repeating: "a", count: PaneLimits.maximumPath + 1)
        func tile(_ edit: (inout PaneTile) -> Void) -> PaneMessage {
            var copy = PaneProtocolTests.tile
            edit(&copy)
            return .tile(copy)
        }
        return [
            ("relative file", .open(PaneOpen(file: "README.md", size: size, theme: theme))),
            ("long file", .open(PaneOpen(file: "/" + long, size: size, theme: theme))),
            ("NUL in file", .open(PaneOpen(file: "/a\0b.md", size: size, theme: theme))),
            ("zero width", .resize(PaneSize(pixelWidth: 0, pixelHeight: 10, scale: 2))),
            ("huge pane", .resize(PaneSize(pixelWidth: 100_000, pixelHeight: 10, scale: 2))),
            ("scale", .resize(PaneSize(pixelWidth: 10, pixelHeight: 10, scale: 0))),
            ("NaN scale", .resize(PaneSize(pixelWidth: 10, pixelHeight: 10, scale: .nan))),
            ("negative top", .requestTiles(PaneTileRequest(generation: 1, top: -1, bottom: 10))),
            ("bottom above top", .requestTiles(PaneTileRequest(generation: 1, top: 10, bottom: 5))),
            ("huge top", .requestTiles(PaneTileRequest(generation: 1, top: Int.max, bottom: Int.max))),
            ("negative scroll", .command(.scrolled(top: -1))),
            ("negative generation", .click(PanePoint(generation: -1, left: 0, top: 0))),
            ("long query", .command(.find(String(repeating: "x", count: PaneLimits.maximumFindQuery + 1)))),
            ("shm without slash", tile { $0.sharedMemoryName = "peep1" }),
            ("long shm", tile { $0.sharedMemoryName = "/" + String(repeating: "p", count: 31) }),
            ("shm path", tile { $0.sharedMemoryName = "/../etc/passwd" }),
            ("shm space", tile { $0.sharedMemoryName = "/peep 1" }),
            ("bare slash", tile { $0.sharedMemoryName = "/" }),
            ("zero tile", tile { $0.height = 0 }),
            (
                "too many links",
                tile {
                    $0.links = Array(
                        repeating: PaneLink(left: 0, top: 0, width: 1, height: 1, url: "#"),
                        count: PaneLimits.maximumLinksPerTile + 1)
                }
            ),
            (
                "long link",
                tile { $0.links = [PaneLink(left: 0, top: 0, width: 1, height: 1, url: long + long + long)] }
            ),
            ("NaN time", .state(PaneState(file: "/a.md", openedAt: .nan, opener: nil))),
            ("long status", .status(String(repeating: "s", count: PaneLimits.maximumText + 1))),
        ]
    }()

    @Test("refuses fields outside the limits, when writing and when reading", arguments: invalid.map(\.0))
    func limits(_ name: String) throws {
        let message = try #require(Self.invalid.first { $0.0 == name }).1
        #expect(throws: PaneProtocolError.self) { try message.validate() }
        #expect(throws: PaneProtocolError.self) { try PaneFrame.encode(message) }
        // A peer that skips validation: the reader still refuses (NaN doesn't encode as JSON).
        guard let json = try? JSONEncoder().encode(message) else {
            return
        }
        var frame = withUnsafeBytes(of: UInt32(json.count).bigEndian) { Data($0) }
        frame.append(json)
        var reader = PaneFrameReader()
        #expect(throws: PaneProtocolError.self) { try reader.read(frame) }
    }
}
