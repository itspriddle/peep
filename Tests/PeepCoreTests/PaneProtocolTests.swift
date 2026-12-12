import Foundation
import Testing

@testable import PeepCore

@Suite("Pane protocol")
struct PaneProtocolTests {
    static let grid = PaneGrid(columns: 49, rows: 38, cellWidth: 16, cellHeight: 33)
    static let theme = PaneTheme(palette: TerminalThemeTests.solarizedDark, isDark: true)
    static let block = "block:01a26768-c7ad-7e86-b8cd-39949f6cd895"
    static let session = "session:01a25de3-9cf4-741e-a7f2-e4c0eba7700c"

    static func open(
        file: String = "/Users/me/README.md", block: String = block, session: String = session, grid: PaneGrid = grid,
        opener: String? = nil
    ) -> PaneMessage {
        .open(PaneOpen(file: file, rexBlock: block, rexSession: session, grid: grid, theme: theme, opener: opener))
    }

    static func summary(
        block: String = block, session: String = session, file: String = "/Users/me/README.md",
        openedAt: Double = 1_765_000_000.5, opener: String? = nil
    ) -> PaneSummary {
        PaneSummary(rexBlock: block, rexSession: session, file: file, openedAt: openedAt, opener: opener)
    }

    static let messages: [PaneMessage] =
        [
            open(opener: "block:01a2682a-a8a2-7680-bc44-c811d12b083a"),
            .open(
                PaneOpen(
                    file: "/tmp/a.md", rexBlock: block, rexSession: session,
                    grid: PaneGrid(columns: 80, rows: 24, cellWidth: 0, cellHeight: 0),
                    theme: PaneTheme(themeID: "serif", isDark: false))),
            .resize(grid),
            .theme(theme),
        ] + PaneScroll.allCases.map { .command(.scroll($0)) } + [
            .command(.back), .command(.forward), .command(.zoomIn), .command(.zoomOut), .command(.zoomReset),
            .command(.popOut), .command(.copy), .command(.find("needle")), .command(.findNext),
            .command(.findPrevious), .command(.endFind),
            .queryState,
            .listPanes,
            .panes([]),
            .panes([summary(), summary(file: "/tmp/b.md", openedAt: 1_765_000_100, opener: block)]),
            .state(PaneState(file: "/Users/me/README.md", title: "Peep", openedAt: 1_765_000_000.5, opener: nil)),
            .overlay(PaneOverlay(isShown: true)),
            .overlay(PaneOverlay(isShown: false, reason: "Peep can't find this pane's Rex window.")),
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
        return [
            ("relative file", open(file: "README.md")),
            ("long file", open(file: "/" + long)),
            ("NUL in file", open(file: "/a\0b.md")),
            ("block without kind", open(block: "01a26768-c7ad-7e86-b8cd-39949f6cd895")),
            ("session as block", open(block: session)),
            ("block with a path", open(block: "block:../../etc")),
            ("empty block", open(block: "block:")),
            ("long block", open(block: "block:" + String(repeating: "a", count: 65))),
            ("session without kind", open(session: "01a25de3")),
            ("bad opener", open(opener: "someone else")),
            ("zero columns", .resize(PaneGrid(columns: 0, rows: 10, cellWidth: 16, cellHeight: 33))),
            ("huge rows", .resize(PaneGrid(columns: 10, rows: 100_000, cellWidth: 16, cellHeight: 33))),
            ("negative cell", .resize(PaneGrid(columns: 10, rows: 10, cellWidth: -1, cellHeight: 33))),
            ("huge cell", .resize(PaneGrid(columns: 10, rows: 10, cellWidth: 16, cellHeight: 5000))),
            ("long query", .command(.find(String(repeating: "x", count: PaneLimits.maximumFindQuery + 1)))),
            ("NaN time", .state(PaneState(file: "/a.md", title: "", openedAt: .nan, opener: nil))),
            ("long title", .state(PaneState(file: "/a.md", title: long + long + long, openedAt: 0, opener: nil))),
            ("long reason", .overlay(PaneOverlay(isShown: false, reason: long + long + long))),
            ("long status", .status(String(repeating: "s", count: PaneLimits.maximumText + 1))),
            ("too many panes", .panes(Array(repeating: summary(), count: PaneLimits.maximumPanes + 1))),
            ("pane with a bad block", .panes([summary(), summary(block: "block:../x")])),
            ("pane with a session as block", .panes([summary(block: session)])),
            ("pane with a bad session", .panes([summary(session: "session:")])),
            ("pane with a relative file", .panes([summary(file: "README.md")])),
            ("pane with a long file", .panes([summary(file: "/" + long)])),
            ("pane with NaN time", .panes([summary(openedAt: .nan)])),
            ("pane with a negative time", .panes([summary(openedAt: -1)])),
            ("pane with a bad opener", .panes([summary(opener: "me")])),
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

    @Test("a pane list holds the most panes allowed")
    func fullList() throws {
        let panes = (0..<PaneLimits.maximumPanes).map { Self.summary(openedAt: Double($0)) }
        var reader = PaneFrameReader()
        #expect(try reader.read(PaneFrame.encode(.panes(panes))) == [.panes(panes)])
    }

    @Test("a pane list answer is newest first, capped, without invalid entries, and fits a frame")
    func listing() throws {
        let invalid = Self.summary(file: "relative.md", openedAt: 5_000)
        let panes = (0..<300).map { Self.summary(file: "/tmp/\($0).md", openedAt: Double($0)) } + [invalid]
        guard case .panes(let listed) = PaneMessage.panes(listing: panes.shuffled()) else {
            Issue.record("not a pane list")
            return
        }
        #expect(listed.count == PaneLimits.maximumPanes)
        #expect(listed.first?.file == "/tmp/299.md")
        #expect(listed.map(\.openedAt) == listed.map(\.openedAt).sorted(by: >))
        #expect(!listed.contains(invalid))

        // Long paths full of characters JSON escapes (six bytes each) don't fit 256 to a frame.
        let control = "/" + String(repeating: "\u{1}", count: PaneLimits.maximumPath - 1)
        let huge = (0..<PaneLimits.maximumPanes).map { Self.summary(file: control, openedAt: Double($0)) }
        #expect(throws: PaneProtocolError.self) { try PaneFrame.encode(.panes(huge)) }
        let fitted = PaneMessage.panes(listing: huge)
        guard case .panes(let kept) = fitted else {
            Issue.record("not a pane list")
            return
        }
        #expect(!kept.isEmpty && kept.count < huge.count)
        #expect(kept.first?.openedAt == Double(PaneLimits.maximumPanes - 1), "the newest are kept")
        _ = try PaneFrame.encode(fitted)
    }
}
