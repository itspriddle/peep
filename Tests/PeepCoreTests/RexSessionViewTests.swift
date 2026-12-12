import CoreGraphics
import Foundation
import Testing

@testable import PeepCore

/// Rex's captured `session.view`, `block call size`, and event output (M8).
enum RexFixtures {
    static let left = "block:01a2686e-0bfa-7e4c-8f53-34a94e2b440e"
    static let middle = "block:01a2686e-1e43-7196-a4f2-f7a7846c314f"
    static let lower = "block:01a2686e-6b9a-7be6-bb0d-831e2b056eef"
    static let right = "block:01a2686e-0c7f-79cf-bf87-f8eac8dadafa"
    static let secondWindow = "block:01a2686e-0ea2-7e77-a14e-8df78a07c65a"
    static let thirdWindow = "block:01a2686e-6cce-7eb5-a719-8f3dab4e26c9"
    static let session = "session:01a2686e-0bfa-7d0f-90db-4839137cff15"

    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/rex"))
        return try Data(contentsOf: url)
    }

    static func view(_ name: String) throws -> RexSessionView {
        try RexSessionView(json: data("session-view-\(name).json"))
    }
}

@Suite("Rex session view")
struct RexSessionViewTests {
    @Test("a split: the active window's block fills it, another window's blocks are hidden")
    func split() throws {
        let view = try RexFixtures.view("split")
        #expect(view.label == "peep-fixtures")
        #expect(view.sessionID == RexFixtures.session)
        #expect(view.windows.count == 2)
        #expect(
            view.placement(of: RexFixtures.secondWindow)
                == .shown(CGRect(x: 0, y: 0, width: 1, height: 1), floating: false))
        #expect(view.placement(of: RexFixtures.left) == .hidden(.inactiveWindow))
        #expect(view.focusedBlockID == RexFixtures.secondWindow)
        #expect(
            view.blockIDs
                == [
                    RexFixtures.left, RexFixtures.middle, RexFixtures.lower, RexFixtures.right,
                    RexFixtures.secondWindow,
                ])
    }

    @Test("nested splits give each block its fraction of the window")
    func nested() throws {
        var view = try RexFixtures.view("split")
        view.activeWindowID = view.windows[0].id
        #expect(
            view.placement(of: RexFixtures.left) == .shown(CGRect(x: 0, y: 0, width: 0.25, height: 1), floating: false))
        #expect(
            view.placement(of: RexFixtures.middle)
                == .shown(CGRect(x: 0.25, y: 0, width: 0.25, height: 0.5), floating: false))
        #expect(
            view.placement(of: RexFixtures.lower)
                == .shown(CGRect(x: 0.25, y: 0.5, width: 0.25, height: 0.5), floating: false))
        #expect(
            view.placement(of: RexFixtures.right)
                == .shown(CGRect(x: 0.5, y: 0, width: 0.5, height: 1), floating: false))
    }

    @Test("a zoomed block fills its window and hides the others")
    func zoomed() throws {
        let view = try RexFixtures.view("zoomed")
        #expect(view.windows[0].zoomedBlockID == RexFixtures.middle)
        #expect(view.windows[1].zoomedBlockID == nil)
        #expect(
            view.placement(of: RexFixtures.middle) == .shown(CGRect(x: 0, y: 0, width: 1, height: 1), floating: false))
        #expect(view.placement(of: RexFixtures.left) == .hidden(.zoomed))
        #expect(view.placement(of: RexFixtures.secondWindow) == .hidden(.inactiveWindow))
    }

    @Test("a floating block is placed in the floating area; a minimized one is hidden")
    func floating() throws {
        let floating = try RexFixtures.view("floating")
        #expect(
            floating.placement(of: RexFixtures.lower)
                == .shown(CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5), floating: true))
        #expect(
            floating.placement(of: RexFixtures.middle)
                == .shown(CGRect(x: 0.25, y: 0, width: 0.25, height: 1), floating: false))
        let minimized = try RexFixtures.view("minimized")
        #expect(minimized.placement(of: RexFixtures.lower) == .hidden(.minimized))
        #expect(minimized.placement(of: RexFixtures.middle) != .hidden(.minimized))
        #expect(minimized.blockIDs.contains(RexFixtures.lower))
    }

    @Test("with a third window active, the others' blocks are hidden")
    func thirdWindow() throws {
        let view = try RexFixtures.view("two-windows")
        #expect(view.windows.map(\.label) == ["Window 0ae07e8c", "Window c38d0d22", "Window c7daf1c6"])
        #expect(
            view.placement(of: RexFixtures.thirdWindow)
                == .shown(CGRect(x: 0, y: 0, width: 1, height: 1), floating: false))
        #expect(view.placement(of: RexFixtures.middle) == .hidden(.inactiveWindow))
        #expect(view.focusedBlockID == RexFixtures.thirdWindow)
    }

    @Test("a closed block is missing")
    func missing() throws {
        let view = try RexFixtures.view("split")
        #expect(view.placement(of: "block:00000000-0000-7000-8000-000000000000") == .hidden(.missing))
    }

    @Test("unknown keys and missing optional fields decode")
    func tolerant() throws {
        let json = """
            {"session_id":"session:a","label":"x","active_window_id":"window:a","future":{"a":[1,2]},
             "windows":[{"window_id":"window:a","zoomed_block_id":"","shiny":true,
               "layers":[{"kind":"tiled","layout":{"rect":[0,0,1,1],"block_id":"block:a","extra":1},
                          "blocks":[{"block_id":"block:a","novel":"yes"}]}]}]}
            """
        let view = try RexSessionView(json: Data(json.utf8))
        #expect(view.windows[0].zoomedBlockID == nil)
        #expect(view.placement(of: "block:a") == .shown(CGRect(x: 0, y: 0, width: 1, height: 1), floating: false))
        #expect(throws: (any Error).self) { try RexSessionView(json: Data("[]".utf8)) }
    }

    @Test("block size: displayed when a client wants it")
    func blockSize() throws {
        let displayed = try RexBlockSize(json: RexFixtures.data("block-size-displayed.json"))
        #expect(displayed == RexBlockSize(columns: 145, rows: 59, cellWidth: 16, cellHeight: 33, isDisplayed: true))
        #expect(displayed.grid == PaneGrid(columns: 145, rows: 59, cellWidth: 16, cellHeight: 33))
        let undisplayed = try RexBlockSize(json: RexFixtures.data("block-size-undisplayed.json"))
        #expect(!undisplayed.isDisplayed)
        #expect(undisplayed.columns == 80)
    }

    @Test("events name the session they're about")
    func events() throws {
        let text = try #require(String(bytes: RexFixtures.data("events.jsonl"), encoding: .utf8))
        let lines = text.split(separator: "\n")
        #expect(lines.count == 8)
        for line in lines {
            #expect(RexEvent.sessionID(inLine: Data(line.utf8)) == RexFixtures.session)
        }
        #expect(RexEvent.sessionID(inLine: Data(#"{"type":"server_event","payload":{}}"#.utf8)) == nil)
        #expect(RexEvent.sessionID(inLine: Data("not json".utf8)) == nil)
    }
}
