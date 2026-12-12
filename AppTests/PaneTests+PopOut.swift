import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Pop out (M8): `o` in a pane opens its file in a window at the same place.
extension PaneTests {
    @Test("pop out opens the file in a window at the pane's reading position; the pane stays")
    func popOut() async throws {
        let files = try Self.makeFiles()
        let recorder = Recorder()
        let session = try await PaneOverlayTests.openShown(files.main, recorder: recorder)
        defer { session.end() }
        var activations = 0
        session.activateApp = { activations += 1 }
        let paneCoordinator = try #require(session.renderer?.coordinator)
        try await paneCoordinator.scroll(toSourceLine: 151)
        let paneLine = try await paneCoordinator.currentSourceLine()
        #expect(paneLine > 100, "scrolled well down: \(paneLine)")

        let document = try #require(await session.popOut())
        defer { document.close() }
        #expect(NSDocumentController.shared.document(for: files.main) === document)
        #expect(activations == 1)
        let controller = try #require(document.windowControllers.first as? DocumentWindowController)
        try await Self.waitUntil { controller.coordinator.hasLoadedPage && controller.pendingSourceLine == nil }
        // The first page's ready step scrolls after the load; read until it has.
        var measured = 0.0
        for _ in 0..<100 {
            measured = try await controller.coordinator.currentSourceLine()
            if abs(measured - paneLine) < 4 {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(abs(measured - paneLine) < 4, "window at \(measured), pane at \(paneLine)")
        #expect(session.renderer?.window.isVisible == true, "the pane stays")
        #expect(!session.hasEnded)
    }
}
