import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Clicks in an overlay (M8): the overlay is never key, so the tracker tells Rex.
extension RexLayoutTrackerTests {
    @Test("a click in the overlay focuses the pane in Rex, activating Rex when it isn't active")
    func focuses() async throws {
        let harness = try Harness()
        var activations = 0
        var environment = harness.environment
        environment.activateRex = { activations += 1 }
        let tracker = RexLayoutTracker(environment: environment)
        tracker.focus(Self.middle)
        #expect(activations == 0, "not a followed pane")
        tracker.follow(Self.middle, grid: Self.grid) { _ in }
        tracker.focus(Self.middle)
        #expect(activations == 1)
        try await PaneTests.waitUntil { harness.rex.runs.contains(["focus", Self.middle.block]) }
        harness.isRexFrontmost = true
        tracker.focus(Self.middle)
        #expect(activations == 1, "Rex is already active")
        tracker.stopFollowing(Self.middle)
    }
}
