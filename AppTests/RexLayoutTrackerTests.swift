import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// The Rex layout tracker (M8) over a fake `rex` (the captured fixtures), window list, clock, and
/// preferences: no real Rex and no timers.
@MainActor
@Suite("Rex layout tracker", .serialized, .timeLimit(.minutes(1)))
struct RexLayoutTrackerTests {
    static let session = "session:01a2686e-0bfa-7d0f-90db-4839137cff15"
    static let middle = RexPaneID(block: "block:01a2686e-1e43-7196-a4f2-f7a7846c314f", session: session)
    static let left = RexPaneID(block: "block:01a2686e-0bfa-7e4c-8f53-34a94e2b440e", session: session)
    static let lower = RexPaneID(block: "block:01a2686e-6b9a-7be6-bb0d-831e2b056eef", session: session)
    static let grid = PaneGrid(columns: 36, rows: 43, cellWidth: 16, cellHeight: 33)
    static let rexWindow = RexWindow(number: 42, title: "", bounds: CGRect(x: 100, y: 50, width: 1200, height: 800))
    /// The middle pane's overlay in `rexWindow` with `grid`: body (408, 132, 288, 710) in Core
    /// Graphics' coordinates, less the last row, flipped on a 1000-point main screen.
    static let middleFrame = NSRect(x: 408, y: 175, width: 288, height: 693)

    nonisolated static let fixtures = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Tests/PeepCoreTests/Fixtures/rex", directoryHint: .isDirectory)

    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appending(path: name))
    }

    /// The tracker's surroundings, which tests change between ticks.
    @MainActor
    final class Harness {
        let rex = FakeRexRunner()
        var now: TimeInterval = 100
        var windows = [RexLayoutTrackerTests.rexWindow]
        var preferences = RexPreferences(insets: .standard, focusedSession: RexLayoutTrackerTests.session)
        var isRexFrontmost = false
        var order: [Int] = []
        var states: [RexPaneID: [PanePlacementState]] = [:]
        /// Each reported state's placement (nil for hidden).
        var placements: [RexPaneID: [PanePlacement?]] { states.mapValues { $0.map(\.placement) } }
        lazy var tracker = RexLayoutTracker(environment: environment)

        var environment: RexLayoutEnvironment {
            var environment = RexLayoutEnvironment(
                runner: rex, windows: { [unowned self] in windows }, windowOrder: { [unowned self] in order },
                preferences: { [unowned self] in preferences },
                isRexFrontmost: { [unowned self] in isRexFrontmost }, primaryScreenHeight: { 1000 }, scale: { _ in 2 },
                now: { [unowned self] in now })
            environment.eventsRestartDelay = .zero
            environment.schedulesTimer = false
            return environment
        }

        init(view: String = "floating") throws {
            rex.setView(try RexLayoutTrackerTests.fixture("session-view-\(view).json"))
            let size = try RexLayoutTrackerTests.fixture("block-size-displayed.json")
            for pane in [RexLayoutTrackerTests.middle, RexLayoutTrackerTests.left, RexLayoutTrackerTests.lower] {
                rex.setSize(size, for: pane.block)
            }
        }

        func follow(_ pane: RexPaneID, grid: PaneGrid = RexLayoutTrackerTests.grid) async {
            tracker.follow(pane, grid: grid) { [unowned self] in states[pane, default: []].append($0) }
            await tracker.refreshAll()
        }

        /// Ticks, then ticks again once the layout has settled.
        func settle() {
            tracker.tick()
            now += RexLayoutTracker.settleDelay + 0.01
            tracker.tick()
        }

        func useView(_ name: String) async throws {
            rex.setView(try RexLayoutTrackerTests.fixture("session-view-\(name).json"))
            await tracker.refreshAll()
        }

        func last(_ pane: RexPaneID) -> PanePlacement?? {
            placements[pane]?.last
        }

        /// Why the pane is hidden, as last reported (nil when placed, or hidden with no reason).
        func reason(_ pane: RexPaneID) -> PaneHiddenReason? {
            states[pane]?.last?.reason
        }
    }

    @Test("places a tiled pane over its body, less the last row, once the layout settles")
    func places() async throws {
        let harness = try Harness()
        await harness.follow(Self.middle)
        harness.tracker.tick()
        #expect(harness.placements[Self.middle] == nil, "nothing while the new layout settles")
        harness.now += 0.2
        harness.tracker.tick()
        #expect(harness.placements[Self.middle] == nil)
        harness.now += 0.21
        harness.tracker.tick()
        #expect(
            harness.placements[Self.middle] == [
                PanePlacement(frame: Self.middleFrame, rexWindowNumber: 42, cornerRadius: 10)
            ])
        harness.tracker.tick()
        #expect(harness.placements[Self.middle]?.count == 1, "reported only when it changes")
        harness.tracker.stopFollowing(Self.middle)
    }

    @Test("when Rex raises its window over the overlay, the same placement is reported again")
    func restacks() async throws {
        let harness = try Harness()
        await harness.follow(Self.middle)
        harness.tracker.setOverlayWindow(7, for: Self.middle)
        harness.order = [7, 42]
        harness.settle()
        #expect(harness.placements[Self.middle]?.count == 1)
        harness.tracker.tick()
        #expect(harness.placements[Self.middle]?.count == 1, "still above Rex: nothing to do")
        harness.order = [42, 7]
        harness.tracker.tick()
        #expect(harness.placements[Self.middle]?.count == 2)
        #expect(harness.placements[Self.middle]?.last == harness.placements[Self.middle]?.first)
        #expect(RexLayoutTracker.isOrdered(7, above: 42, in: [99, 42]) == false, "an overlay not on screen")
        #expect(RexLayoutTracker.isOrdered(7, above: 42, in: [7, 99]), "no Rex window: nothing to fix")
        harness.tracker.stopFollowing(Self.middle)
    }

    @Test("moving the Rex window moves the overlay at once; changing the chrome settles first")
    func moves() async throws {
        let harness = try Harness()
        await harness.follow(Self.middle)
        harness.settle()
        harness.windows[0].bounds.origin.x += 50
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame.offsetBy(dx: 50, dy: 0))

        harness.preferences.insets = RexChromeInsets(preferences: ["paneDensity": "compact"])
        harness.now += RexLayoutTracker.preferencesInterval + 0.01
        harness.tracker.tick()
        #expect(harness.last(Self.middle) == .some(nil))
        harness.now += RexLayoutTracker.settleDelay + 0.01
        harness.tracker.tick()
        // Compact: area (150, 91, 1200, 759); the card's left gap is 1, its right 1.
        #expect(harness.last(Self.middle)??.frame == NSRect(x: 451, y: 1000 - (91 + 35 + 693), width: 288, height: 693))
        #expect(harness.last(Self.middle)??.cornerRadius == 0)
        harness.tracker.stopFollowing(Self.middle)
    }

    @Test("another active window, a zoomed block, and a minimized floating pane hide the overlay")
    func hides() async throws {
        let harness = try Harness()
        await harness.follow(Self.left)
        await harness.follow(Self.lower)
        await harness.follow(Self.middle)
        harness.settle()
        #expect(harness.last(Self.left)??.frame.width == 288)
        // The floating pane: area (100, 88, 1200, 762), its card inset 2, its header 36: body
        // (342, 278.4, 596, 341), rounded inward. The test grid is far bigger than that body, so
        // it counts as another client's: the body less one cell (16.5 pt).
        #expect(harness.last(Self.lower)??.frame == NSRect(x: 342, y: 1000 - 602, width: 596, height: 602 - 279))

        try await harness.useView("minimized")
        harness.tracker.tick()
        #expect(harness.last(Self.lower) == .some(nil))
        #expect(harness.last(Self.left)??.frame.width == 288)

        try await harness.useView("zoomed")
        harness.settle()
        #expect(harness.last(Self.left) == .some(nil))
        #expect(
            harness.last(Self.middle)??.frame == NSRect(x: 108, y: 175, width: 288, height: 693), "fills the window")

        try await harness.useView("split")
        harness.tracker.tick()
        #expect(harness.last(Self.middle) == .some(nil), "another window is active")
        for pane in [Self.left, Self.lower, Self.middle] {
            harness.tracker.stopFollowing(pane)
        }
    }

    @Test("a closed block, an undisplayed one, or a missing Rex window hides the overlay")
    func missing() async throws {
        let harness = try Harness()
        await harness.follow(Self.middle)
        harness.settle()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame)

        harness.windows = []
        harness.tracker.tick()
        #expect(harness.last(Self.middle) == .some(nil))
        harness.windows = [Self.rexWindow]
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame)

        harness.rex.setSize(try Self.fixture("block-size-undisplayed.json"), for: Self.middle.block)
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.last(Self.middle) == .some(nil))
        harness.rex.setSize(try Self.fixture("block-size-displayed.json"), for: Self.middle.block)
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame)

        let text = try #require(String(bytes: Self.fixture("session-view-floating.json"), encoding: .utf8))
        let closed = text.replacingOccurrences(
            of: Self.middle.block, with: "block:00000000-0000-7000-8000-000000000000")
        harness.rex.setView(Data(closed.utf8))
        harness.rex.setSize(nil, for: Self.middle.block)
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.last(Self.middle) == .some(nil))
        harness.tracker.stopFollowing(Self.middle)
    }

    @Test("a grid update resizes the overlay; without cell sizes Rex's are used")
    func grid() async throws {
        let harness = try Harness()
        await harness.follow(Self.middle, grid: PaneGrid(columns: 36, rows: 43, cellWidth: 0, cellHeight: 0))
        harness.settle()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame, "the block's 16 × 33 cells")
        harness.tracker.update(Self.middle, grid: PaneGrid(columns: 30, rows: 21, cellWidth: 16, cellHeight: 33))
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.frame == NSRect(x: 408, y: 1000 - (132 + 330), width: 240, height: 330))
        harness.tracker.stopFollowing(Self.middle)
    }

    @Test("with two Rex windows, the pairing learned while Rex is in front picks one")
    func twoWindows() async throws {
        let harness = try Harness()
        let other = RexWindow(number: 7, title: "", bounds: Self.rexWindow.bounds.offsetBy(dx: 30, dy: 30))
        harness.windows = [other, Self.rexWindow]
        await harness.follow(Self.middle)
        harness.settle()
        #expect(harness.placements[Self.middle] == [nil], "same-size windows are ambiguous")
        #expect(harness.reason(Self.middle) == .unmatchedWindow)

        harness.isRexFrontmost = true
        harness.windows = [Self.rexWindow, other]
        harness.now += RexLayoutTracker.preferencesInterval + 0.01
        harness.tracker.tick()
        #expect(harness.placements[Self.middle] == [nil], "one sample isn't enough")
        harness.now += RexLayoutTracker.preferencesInterval + 0.01
        harness.tracker.tick()
        harness.now += RexLayoutTracker.settleDelay + 0.01
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.rexWindowNumber == 42)
        harness.windows = [other, Self.rexWindow]
        harness.isRexFrontmost = false
        harness.now += RexLayoutTracker.preferencesInterval + 0.01
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.rexWindowNumber == 42, "the pairing holds")
        harness.tracker.stopFollowing(Self.middle)
    }

    @Test("events for a followed session refresh it; the stream starts again when it ends")
    func events() async throws {
        let harness = try Harness()
        await harness.follow(Self.middle)
        try await PaneTests.waitUntil { harness.rex.eventsStarted == 1 }
        let calls = harness.rex.callCount
        harness.rex.send(#"{"type":"session_event","payload":{"session_id":"session:other","event":{}}}"#)
        harness.rex.send(#"{"type":"session_event","payload":{"session_id":"\#(Self.session)","event":{}}}"#)
        try await PaneTests.waitUntil { harness.rex.callCount >= calls + 2 }
        await harness.tracker.refreshAll()
        #expect(harness.rex.callCount >= calls + 2)

        harness.rex.endEvents()
        try await PaneTests.waitUntil { harness.rex.eventsStarted == 2 }
        harness.tracker.stopFollowing(Self.middle)
    }

    @Test("nothing runs until a pane is followed; stopping the last one stops events and callbacks")
    func stops() async throws {
        let harness = try Harness()
        #expect(!harness.tracker.isRunning)
        harness.tracker.tick()
        #expect(harness.rex.callCount == 0)

        await harness.follow(Self.middle)
        await harness.follow(Self.left)
        #expect(harness.tracker.isRunning)
        try await PaneTests.waitUntil { harness.rex.eventsStarted == 1 }
        harness.settle()
        #expect(harness.placements[Self.middle]?.count == 1)

        harness.tracker.stopFollowing(Self.middle)
        #expect(harness.tracker.isRunning, "another pane is still followed")
        harness.windows[0].bounds.origin.y += 10
        harness.tracker.tick()
        #expect(harness.placements[Self.middle]?.count == 1)
        #expect(harness.placements[Self.left]?.count == 2)

        harness.tracker.stopFollowing(Self.left)
        #expect(!harness.tracker.isRunning)
        try await PaneTests.waitUntil { harness.rex.eventsStopped == 1 }
        harness.windows[0].bounds.origin.y += 10
        harness.tracker.tick()
        #expect(harness.placements[Self.left]?.count == 2)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.rex.eventsStarted == 1, "not started again")
    }
}
