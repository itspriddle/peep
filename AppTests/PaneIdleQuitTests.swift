import AppKit
import Foundation
import Testing

@testable import PeepApp

/// A launch only for Rex panes quits once the last pane is gone and no window is open, after a
/// grace period that a new pane or a window cancels (#134).
@MainActor
@Suite("Pane-only launches quit when idle", .serialized, .timeLimit(.minutes(1)))
final class PaneIdleQuitTests {
    var clients = 0
    var windows = 0
    var quits = 0

    func makeQuit(grace: Duration = .milliseconds(100)) -> PaneIdleQuit {
        PaneIdleQuit(
            gracePeriod: grace, hasClients: { [weak self] in (self?.clients ?? 0) > 0 },
            hasWindows: { [weak self] in (self?.windows ?? 0) > 0 }, quit: { [weak self] in self?.quits += 1 })
    }

    @Test("quits after the grace period once the last client is gone")
    func quits() async throws {
        let idle = makeQuit()
        clients = 1
        idle.update()
        #expect(!idle.isWaiting)
        clients = 0
        idle.update()
        #expect(idle.isWaiting)
        try await Task.sleep(for: .milliseconds(30))
        #expect(quits == 0, "not before the grace period")
        try await Task.sleep(for: .milliseconds(300))
        #expect(quits == 1)
        #expect(!idle.isWaiting)
    }

    @Test("a client connecting during the grace period cancels it")
    func clientCancels() async throws {
        let idle = makeQuit()
        idle.update()
        #expect(idle.isWaiting)
        clients = 1
        idle.update()
        #expect(!idle.isWaiting)
        try await Task.sleep(for: .milliseconds(300))
        #expect(quits == 0)
    }

    @Test("never quits while a window is open, even one that opened without a notice")
    func windowsKeepItRunning() async throws {
        let idle = makeQuit()
        windows = 1
        idle.update()
        #expect(!idle.isWaiting)
        windows = 0
        idle.update()
        #expect(idle.isWaiting)
        // A window opens during the wait without anyone calling `update()`.
        windows = 1
        try await Task.sleep(for: .milliseconds(300))
        #expect(quits == 0)
        #expect(!idle.isWaiting)
    }

    @Test("a window becoming key cancels the wait")
    func windowNotificationCancels() async throws {
        let idle = makeQuit(grace: .seconds(30))
        defer { idle.cancel() }
        let center = NotificationCenter()
        idle.observeWindows(center: center)
        idle.update()
        #expect(idle.isWaiting)
        windows = 1
        center.post(name: NSWindow.didBecomeKeyNotification, object: nil)
        #expect(!idle.isWaiting)
    }

    @Test("the app's pane server tells it when connections come and go")
    func serverConnections() async throws {
        let folder = URL(filePath: "/tmp", directoryHint: .isDirectory)
            .appending(path: "peep-idle-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        let server = PaneServer(socketURL: folder.appending(path: "test.sock"))
        try server.start()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        let idle = PaneIdleQuit(
            gracePeriod: .seconds(30), hasClients: { [weak server] in server?.hasConnections ?? false },
            hasWindows: { false }, quit: { [weak self] in self?.quits += 1 })
        server.onConnectionsChange = { [weak idle] in idle?.update() }
        defer { idle.cancel() }
        idle.update()
        #expect(idle.isWaiting)
        let path = server.socketURL.path(percentEncoded: false)
        let client = try await Task.detached { try PaneServerTests.Client(path: path) }.value
        try await PaneTests.waitUntil { server.hasConnections }
        #expect(!idle.isWaiting, "a connection cancels the wait")
        shutdown(client.descriptor, SHUT_RDWR)
        try await PaneTests.waitUntil { !server.hasConnections }
        #expect(idle.isWaiting, "the last connection closing starts it again")
        #expect(quits == 0)
    }
}
