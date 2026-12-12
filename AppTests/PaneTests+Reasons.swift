import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// A hidden pane's reasons (M8), as the session sends them to the client.
extension PaneTests {
    @Test("a hidden pane's reason is sent when it changes; none while the layout settles")
    func hiddenReasons() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let placing = FakePanePlacing()
        let session = Self.makeSession(recorder, placing: placing)
        defer { session.end() }
        Self.open(files.main, in: session)
        let pane = RexPaneID(block: Self.block, session: Self.session)

        placing.report(pane, .hidden(nil))
        #expect(recorder.overlays.isEmpty, "the client already shows its own screen")
        placing.report(pane, .hidden(.inactiveTab))
        #expect(recorder.overlays == [PaneOverlay(isShown: false, reason: PaneHiddenReason.inactiveTab.message)])
        placing.report(pane, .hidden(.inactiveTab))
        #expect(recorder.overlays.count == 1)
        placing.report(pane, .hidden(.notDisplayed))
        #expect(
            recorder.overlays.last == PaneOverlay(isShown: false, reason: "This pane isn’t shown on this Mac’s screen.")
        )
        placing.report(pane, .hidden(nil))
        #expect(recorder.overlays.last == PaneOverlay(isShown: false), "settling: no reason")
        placing.report(
            pane, .placed(PanePlacement(frame: NSRect(x: 0, y: 0, width: 300, height: 200), rexWindowNumber: 0)))
        #expect(recorder.overlays.last == PaneOverlay(isShown: true))
        #expect(recorder.overlays.count == 4)
    }

    @Test("every hidden reason has a short, plain message of one line")
    func reasonMessages() {
        let messages = PaneHiddenReason.allCases.map(\.message)
        #expect(Set(messages).count == messages.count)
        for message in messages {
            #expect(!message.isEmpty && message.count <= 90, "\(message)")
            #expect(!message.contains("\n"))
            #expect(message.hasSuffix("."))
        }
    }
}
