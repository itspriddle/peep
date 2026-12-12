import CoreGraphics
import Foundation
import Testing

@testable import PeepCore

@Suite("Rex chrome insets")
struct RexChromeInsetsTests {
    @Test("Rex's defaults: comfortable density, headers, toolbar, horizontal tabs")
    func standard() {
        let insets = RexChromeInsets.standard
        #expect(
            insets
                == RexChromeInsets(
                    top: 46, left: 8, right: 8, bottom: 8, gap: 8, header: 36, radius: 10, floatingTop: 38))
        #expect(insets.floatingHeader == 36)
        #expect(insets.floatingLeft == 0 && insets.floatingRight == 0)
    }

    @Test("compact density has no edges, a thin gap, and square corners")
    func compact() {
        let insets = RexChromeInsets(preferences: ["paneDensity": "compact"])
        #expect(
            insets
                == RexChromeInsets(
                    top: 41, left: 0, right: 0, bottom: 0, gap: 2, header: 35, radius: 0, floatingTop: 41))
    }

    @Test("hidden headers take no space, from either preference")
    func headers() {
        let never = RexChromeInsets(preferences: ["paneHeaderVisibility": "never"])
        #expect(never.header == 0 && never.floatingHeader == 0)
        let hover = RexChromeInsets(preferences: ["paneHeaderVisibility": "hover", "showsPaneHeaders": true])
        #expect(hover.header == 0)
        let legacy = RexChromeInsets(preferences: ["showsPaneHeaders": false])
        #expect(legacy.header == 0)
        let shown = RexChromeInsets(preferences: ["showsPaneHeaders": NSNumber(value: true)])
        #expect(shown.header == 36)
    }

    @Test("a toolbar that hides leaves only the edge at the top")
    func toolbar() {
        let insets = RexChromeInsets(preferences: ["toolbarBehavior": "autoHide"])
        #expect(insets.top == 8 && insets.floatingTop == 0)
    }

    @Test("vertical tabs: the sidebar takes its side")
    func verticalTabs() {
        let left = RexChromeInsets(preferences: ["tabStyle": "vertical", "sidebarWidth": 220])
        #expect(left.top == 8 && left.left == 220 && left.right == 8)
        #expect(left.floatingLeft == 220 && left.floatingTop == 0)
        let right = RexChromeInsets(preferences: [
            "tabStyle": "vertical", "sidebarWidth": 200.5, "sidebarPosition": "right",
        ])
        #expect(right.left == 8 && right.right == 200.5 && right.floatingRight == 200.5 && right.floatingTop == 38)
        let collapsed = RexChromeInsets(preferences: [
            "tabStyle": "vertical", "sidebarWidth": 220, "sidebarCollapsed": true,
        ])
        #expect(collapsed.left == 8 && collapsed.top == 8 && collapsed.floatingTop == 38)
    }

    @Test("PeepRexInsets corrects any number, last")
    func overrides() {
        let insets = RexChromeInsets(
            preferences: ["paneDensity": "compact"],
            overrides: ["top": 50, "radius": 4.5, "gap": "wide", "bogus": 3, "header": Double.nan])
        #expect(insets.top == 50 && insets.radius == 4.5)
        #expect(insets.gap == 2 && insets.header == 35)
    }
}

@Suite("Rex pane geometry")
struct RexPaneGeometryTests {
    static let window = CGRect(x: 100, y: 50, width: 1200, height: 800)

    @Test("a tiled pane: the layout area less the gaps that meet other panes, less its header")
    func tiled() {
        let right = RexPaneGeometry.body(
            of: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), floating: false, in: Self.window, insets: .standard)
        #expect(right.body == CGRect(x: 704, y: 132, width: 588, height: 710))
        #expect(right.cornerRadius == 10)
        let whole = RexPaneGeometry.body(
            of: CGRect(x: 0, y: 0, width: 1, height: 1), floating: false, in: Self.window, insets: .standard)
        #expect(whole.body == CGRect(x: 108, y: 132, width: 1184, height: 710))
        let middle = RexPaneGeometry.body(
            of: CGRect(x: 0.25, y: 0, width: 0.25, height: 0.5), floating: false, in: Self.window, insets: .standard)
        #expect(middle.body == CGRect(x: 108 + 296 + 4, y: 132, width: 288, height: 373 - 4 - 36))
    }

    @Test("a floating pane: the floating area, a 2-point inset, and rounded corners")
    func floating() {
        let pane = RexPaneGeometry.body(
            of: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5), floating: true, in: Self.window, insets: .standard)
        #expect(abs(pane.body.minX - 342) < 0.0001)
        #expect(abs(pane.body.minY - 278.4) < 0.0001)
        #expect(abs(pane.body.width - 596) < 0.0001)
        #expect(abs(pane.body.height - 341) < 0.0001)
        #expect(pane.cornerRadius == 10)
    }

    @Test("compact density and vertical tabs change the area")
    func chrome() {
        let window = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let compact = RexPaneGeometry.body(
            of: CGRect(x: 0, y: 0, width: 0.5, height: 1), floating: false, in: window,
            insets: RexChromeInsets(preferences: ["paneDensity": "compact"]))
        #expect(compact.body == CGRect(x: 0, y: 76, width: 499, height: 524))
        #expect(compact.cornerRadius == 0)
        let sidebar = RexPaneGeometry.body(
            of: CGRect(x: 0, y: 0, width: 1, height: 1), floating: false, in: window,
            insets: RexChromeInsets(preferences: ["tabStyle": "vertical", "sidebarWidth": 220]))
        #expect(sidebar.body == CGRect(x: 220, y: 44, width: 772, height: 548))
    }

    @Test("the overlay is the grid less its last row, from the body's top left, flipped to AppKit's coordinates")
    func overlayFromGrid() {
        let body = CGRect(x: 704, y: 132, width: 588, height: 710)
        let grid = PaneGrid(columns: 73, rows: 43, cellWidth: 16, cellHeight: 33)
        let frame = RexPaneGeometry.overlayFrame(body: body, grid: grid, scale: 2, primaryScreenHeight: 1000)
        #expect(frame == CGRect(x: 704, y: 175, width: 584, height: 693))
        let onePoint = RexPaneGeometry.overlayFrame(body: body, grid: grid, scale: 1, primaryScreenHeight: 1000)
        #expect(
            onePoint == CGRect(x: 704, y: 191, width: 588, height: 677),
            "a grid that doesn't fit is another client's: the body less one cell")
    }

    @Test("a grid owned by another Rex client (bigger than this body) sizes only the status row")
    func foreignGrid() {
        // The live case: a remote client's 145×59 grid over a local 897.6×750 body.
        let body = CGRect(x: 375, y: 112, width: 897.6, height: 750)
        let grid = PaneGrid(columns: 145, rows: 59, cellWidth: 16, cellHeight: 33)
        let frame = RexPaneGeometry.overlayFrame(body: body, grid: grid, scale: 2, primaryScreenHeight: 1440)
        #expect(frame == CGRect(x: 375, y: 1440 - 845, width: 897, height: 845 - 112))
        // Within a cell of the body it's this client's: sized by the grid.
        let close = PaneGrid(columns: 112, rows: 46, cellWidth: 16, cellHeight: 33)
        let fitted = RexPaneGeometry.overlayFrame(body: body, grid: close, scale: 2, primaryScreenHeight: 1440)
        #expect(fitted == CGRect(x: 375, y: 1440 - 854, width: 896, height: 854 - 112))
    }

    @Test("without cell sizes the overlay is the body less one row")
    func overlayWithoutCells() {
        let body = CGRect(x: 704, y: 132, width: 588, height: 710)
        let grid = PaneGrid(columns: 73, rows: 43, cellWidth: 0, cellHeight: 0)
        let frame = RexPaneGeometry.overlayFrame(body: body, grid: grid, scale: 2, primaryScreenHeight: 1000)
        #expect(frame == CGRect(x: 704, y: 175, width: 588, height: 693))
    }

    @Test("fractional bodies round inward; tiny ones aren't covered")
    func rounding() {
        let body = CGRect(x: 342, y: 278.4, width: 596, height: 341)
        let grid = PaneGrid(columns: 200, rows: 100, cellWidth: 16, cellHeight: 33)
        let frame = RexPaneGeometry.overlayFrame(body: body, grid: grid, scale: 2, primaryScreenHeight: 900)
        #expect(frame == CGRect(x: 342, y: 900 - 602, width: 596, height: 602 - 279))
        #expect(
            RexPaneGeometry.overlayFrame(
                body: CGRect(x: 0, y: 0, width: 19, height: 400), grid: grid, scale: 2, primaryScreenHeight: 900) == nil
        )
        #expect(
            RexPaneGeometry.overlayFrame(
                body: body, grid: PaneGrid(columns: 80, rows: 1, cellWidth: 16, cellHeight: 33), scale: 2,
                primaryScreenHeight: 900) == nil)
    }

    @Test("mismatch compares the grid's points to the body")
    func mismatch() {
        let grid = PaneGrid(columns: 73, rows: 43, cellWidth: 16, cellHeight: 33)
        let body = CGRect(x: 0, y: 0, width: 588, height: 710)
        #expect(RexPaneGeometry.mismatch(of: grid, scale: 2, with: body) == 4 + 0.5)
        #expect(
            RexPaneGeometry.mismatch(
                of: PaneGrid(columns: 1, rows: 1, cellWidth: 0, cellHeight: 0), scale: 2, with: body) == nil)
    }
}

@Suite("Rex window matching")
struct RexWindowMatchingTests {
    static let session = "session:a"
    static let other = "session:b"
    static let small = RexWindow(number: 10, title: "", bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
    static let large = RexWindow(number: 20, title: "", bounds: CGRect(x: 0, y: 0, width: 1200, height: 800))

    static func match(
        _ windows: [RexWindow], label: String = "work", paired: [Int: String] = [:], focused: String? = session,
        mismatch: (RexWindow) -> Double? = { _ in nil }
    ) -> RexWindow? {
        RexWindowMatching.window(
            for: session, label: label, among: windows,
            pairing: RexWindowPairing(sessions: paired, focusedSession: focused), mismatch: mismatch)
    }

    @Test("a title with the session's label wins")
    func title() {
        let titled = RexWindow(number: 30, title: "Rex - work", bounds: Self.large.bounds)
        let paired = [10: Self.session]
        #expect(Self.match([Self.small, titled], paired: paired) == titled)
        #expect(Self.match([RexWindow(number: 31, title: "work", bounds: .zero), Self.small])?.number == 31)
        #expect(Self.match([RexWindow(number: 32, title: "homework", bounds: .zero)])?.number == 32, "the only window")
        #expect(Self.match([RexWindow(number: 32, title: "homework", bounds: .zero)], focused: nil) == nil)
    }

    @Test("a learned pairing, for any session")
    func paired() {
        let pairing = [10: Self.other, 20: Self.session]
        #expect(Self.match([Self.small, Self.large], paired: pairing, focused: nil) == Self.large)
    }

    @Test("the one unpaired window, for the focused session only")
    func unpaired() {
        let pairing = [10: Self.other]
        #expect(Self.match([Self.small, Self.large], paired: pairing) == Self.large)
        #expect(Self.match([Self.small, Self.large], paired: pairing, focused: Self.other) == nil)
        #expect(Self.match([Self.large]) == Self.large)
        #expect(Self.match([]) == nil)
    }

    @Test("two unpaired windows: the grid's fit decides only with a clear margin")
    func scored() {
        let clear = Self.match([Self.small, Self.large]) { $0.number == 20 ? 1 : 40 }
        #expect(clear == Self.large)
        let close = Self.match([Self.small, Self.large]) { $0.number == 20 ? 1 : 2.5 }
        #expect(close == nil)
        let unknown = Self.match([Self.small, Self.large]) { $0.number == 20 ? 1 : nil }
        #expect(unknown == nil)
    }

    @Test("a pairing is learned from two agreeing samples while Rex is frontmost")
    func learning() throws {
        var pairing = RexWindowPairing()
        pairing.learn(windows: [Self.large, Self.small], focusedSession: Self.session, rexIsFrontmost: true)
        #expect(pairing.sessions.isEmpty)
        pairing.learn(windows: [Self.large, Self.small], focusedSession: Self.session, rexIsFrontmost: true)
        #expect(pairing.sessions == [20: Self.session])
        #expect(pairing.focusedSession == Self.session)

        // A switch caught between two writes isn't learned until it holds.
        pairing.learn(windows: [Self.small, Self.large], focusedSession: Self.session, rexIsFrontmost: true)
        pairing.learn(windows: [Self.small, Self.large], focusedSession: Self.other, rexIsFrontmost: true)
        #expect(pairing.sessions == [20: Self.session])
        pairing.learn(windows: [Self.small, Self.large], focusedSession: Self.other, rexIsFrontmost: true)
        #expect(pairing.sessions == [20: Self.session, 10: Self.other])

        // A session moves to another window; Rex in the background teaches nothing.
        pairing.learn(windows: [Self.large, Self.small], focusedSession: Self.other, rexIsFrontmost: false)
        pairing.learn(windows: [Self.large, Self.small], focusedSession: Self.other, rexIsFrontmost: false)
        #expect(pairing.sessions == [20: Self.session, 10: Self.other])
        pairing.learn(windows: [Self.large, Self.small], focusedSession: Self.other, rexIsFrontmost: true)
        pairing.learn(windows: [Self.large, Self.small], focusedSession: Self.other, rexIsFrontmost: true)
        #expect(pairing.sessions == [20: Self.other])

        // A closed window's pairing goes.
        pairing.learn(windows: [Self.small], focusedSession: nil, rexIsFrontmost: true)
        #expect(pairing.sessions.isEmpty)
    }

    @Test("Rex's lastFocusedSession preference")
    func focusedPreference() {
        let data = Data(#"{"sessionID":"session:01a2686e-0bfa-7d0f-90db-4839137cff15"}"#.utf8)
        #expect(RexWindowPairing.focusedSession(fromPreference: data) == "session:01a2686e-0bfa-7d0f-90db-4839137cff15")
        #expect(RexWindowPairing.focusedSession(fromPreference: Data("{}".utf8)) == nil)
        #expect(RexWindowPairing.focusedSession(fromPreference: Data()) == nil)
    }
}
