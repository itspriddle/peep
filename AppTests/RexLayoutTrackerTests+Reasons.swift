import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Why the tracker hides a pane (M8): the reasons the pane's screen shows.
extension RexLayoutTrackerTests {
    @Test("a hidden pane says why: its tab, zoom, minimized layer, no window, not displayed, closed")
    func reasons() async throws {
        let harness = try Harness()
        await harness.follow(Self.left)
        await harness.follow(Self.lower)
        await harness.follow(Self.middle)
        harness.tracker.tick()
        #expect(harness.states.isEmpty, "settling: hidden with no reason, which isn't news")
        harness.settle()

        try await harness.useView("minimized")
        harness.tracker.tick()
        #expect(harness.reason(Self.lower) == .minimized)
        try await harness.useView("zoomed")
        harness.tracker.tick()
        #expect(harness.reason(Self.left) == .zoomed)
        try await harness.useView("split")
        harness.tracker.tick()
        #expect(harness.reason(Self.middle) == .inactiveTab)

        try await harness.useView("floating")
        harness.settle()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame)
        harness.windows = []
        harness.tracker.tick()
        #expect(harness.reason(Self.middle) == .rexWindowNotOnScreen)
        harness.windows = [Self.rexWindow]
        harness.tracker.tick()

        harness.rex.setSize(try Self.fixture("block-size-undisplayed.json"), for: Self.middle.block)
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.reason(Self.middle) == .notDisplayed)

        let text = try #require(String(bytes: Self.fixture("session-view-floating.json"), encoding: .utf8))
        harness.rex.setView(
            Data(
                text.replacingOccurrences(of: Self.middle.block, with: "block:00000000-0000-7000-8000-000000000000")
                    .utf8))
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.reason(Self.middle) == .closed)
        for pane in [Self.left, Self.lower, Self.middle] {
            harness.tracker.stopFollowing(pane)
        }
    }

    @Test("without an answer from rex, a pane says whether rex is missing or not answering")
    func rexUnavailable() async throws {
        let harness = try Harness()
        harness.rex.setView(nil)
        harness.rex.setInstalled(false)
        await harness.follow(Self.middle)
        harness.tracker.tick()
        #expect(harness.reason(Self.middle) == .rexNotFound)
        harness.rex.setInstalled(true)
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.reason(Self.middle) == .rexNotAnswering)

        harness.rex.setView(try Self.fixture("session-view-floating.json"))
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.last(Self.middle) == .some(nil))
        #expect(harness.reason(Self.middle) == nil, "settling")
        harness.now += RexLayoutTracker.settleDelay + 0.01
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame)

        harness.rex.setView(nil)
        await harness.tracker.refreshAll()
        harness.tracker.tick()
        #expect(harness.last(Self.middle)??.frame == Self.middleFrame, "a failed refresh keeps the last view")
        harness.tracker.stopFollowing(Self.middle)
    }
}
