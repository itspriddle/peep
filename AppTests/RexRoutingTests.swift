import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Markdown clicked in Rex opens in a Rex pane (#134): `DocumentController` sends an Open
/// Documents event's file to the router when the sender is Rex and the setting is on; every
/// other open, and a router that fails, makes a window.
@MainActor
@Suite("Rex clicks open in panes", .serialized, .timeLimit(.minutes(1)))
final class RexRoutingTests {
    /// Records what it was asked to route; answers `succeeds`.
    final class FakeRouter: RexRouting {
        var succeeds = true
        private(set) var routed: [URL] = []

        func route(_ url: URL) async -> Bool {
            routed.append(url)
            return succeeds
        }
    }

    static let rexPID: pid_t = 4242
    static let finderPID: pid_t = 4343

    let folder: URL
    let throwaway: ThrowawayDefaults
    let router = FakeRouter()
    let settings: RexSettings

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(
            path: "peep-rex-routing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        throwaway = try ThrowawayDefaults()
        settings = RexSettings(defaults: throwaway.defaults, isPersistent: true)
        settings.opensClicksInPanes = true
        let controller = try Self.controller
        controller.rexRouter = router
        controller.rexSettings = settings
        controller.bundleIdentifierOfProcess = { pid in
            switch pid {
            case Self.rexPID: "com.superlogical.rex"
            case Self.finderPID: "com.apple.finder"
            default: nil
            }
        }
    }

    isolated deinit {
        for document in NSDocumentController.shared.documents
        where document.fileURL?.deletingLastPathComponent().lastPathComponent == folder.lastPathComponent {
            document.close()
        }
        if let controller = NSDocumentController.shared as? DocumentController {
            controller.rexRouter = nil
            controller.rexSettings = .shared
            controller.bundleIdentifierOfProcess = { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    static var controller: DocumentController {
        get throws { try #require(NSDocumentController.shared as? DocumentController) }
    }

    func file(_ name: String) throws -> URL {
        let url = folder.appending(path: name)
        try Data("# \(name)\n".utf8).write(to: url)
        return url
    }

    /// Records an Open Documents event for `url` from `sender`, then opens `url` as AppKit
    /// does for the event's file; returns the open's document and error.
    func open(_ url: URL, from sender: pid_t?, parameters: AppOpenParameters = AppOpenParameters()) async throws
        -> (NSDocument?, (any Error)?)
    {
        let controller = try Self.controller
        controller.eventLog.record(
            files: [url],
            origin: OpenDocumentsEventLog.Origin(
                parameters: parameters == AppOpenParameters() ? nil : parameters, senderPID: sender))
        return await withCheckedContinuation { continuation in
            controller.openDocument(withContentsOf: url, display: true) { document, _, error in
                continuation.resume(returning: (document, error))
            }
        }
    }

    func hasWindow(_ url: URL) -> Bool {
        !(NSDocumentController.shared.document(for: url)?.windowControllers.isEmpty ?? true)
    }

    @Test("a file Rex sends goes to the router, with no window and no error to show")
    func routes() async throws {
        let url = try file("clicked.md")
        let (document, error) = try await open(url, from: Self.rexPID)
        #expect(router.routed == [url])
        #expect(document == nil)
        #expect((error as? CocoaError)?.code == .userCancelled)
        #expect(!hasWindow(url))
        #expect(try Self.controller.eventLog.isEmpty)
    }

    @Test("with the setting off, a file Rex sends opens a window")
    func settingOff() async throws {
        settings.opensClicksInPanes = false
        let url = try file("off.md")
        let (document, error) = try await open(url, from: Self.rexPID)
        #expect(router.routed.isEmpty)
        #expect(error == nil)
        #expect(document != nil)
        #expect(hasWindow(url))
    }

    @Test("other senders, no sender, and peep's own parameters open windows")
    func otherOpens() async throws {
        let finder = try file("finder.md")
        _ = try await open(finder, from: Self.finderPID)
        #expect(hasWindow(finder))
        let unknown = try file("unknown.md")
        _ = try await open(unknown, from: nil)
        #expect(hasWindow(unknown))
        // `peep --theme` run inside Rex is the CLI's event, never a click.
        let themed = try file("themed.md")
        _ = try await open(themed, from: Self.rexPID, parameters: AppOpenParameters(themeID: "github"))
        try await until { self.hasWindow(themed) }
        #expect(router.routed.isEmpty)
    }

    @Test("when the router fails, the file opens in a window")
    func routerFails() async throws {
        router.succeeds = false
        let url = try file("fallback.md")
        let (document, error) = try await open(url, from: Self.rexPID)
        #expect(router.routed == [url])
        #expect(error == nil)
        #expect(document != nil)
        #expect(hasWindow(url))
    }

    @Test("the helper finds rex: REX_BIN_DIR and PATH, without a pane's location")
    func helperEnvironment() {
        let rex = URL(filePath: "/Users/me/Library/Rex Server.app/Contents/MacOS/rex")
        let environment = RexRouter.environment(
            base: ["PATH": "/usr/bin:/bin", "HOME": "/Users/me", "REX_BLOCK": "block:1", "REX_SESSION": "session:1"],
            rex: rex, loginPath: ["/opt/homebrew/bin", "/usr/bin", "relative"])
        #expect(environment["REX_BIN_DIR"] == "/Users/me/Library/Rex Server.app/Contents/MacOS")
        #expect(
            environment["PATH"]
                == "/Users/me/Library/Rex Server.app/Contents/MacOS:/opt/homebrew/bin:/usr/bin:/bin")
        #expect(environment["HOME"] == "/Users/me")
        #expect(environment["REX_BLOCK"] == nil)
        #expect(environment["REX_SESSION"] == nil)
        let noRex = RexRouter.environment(base: ["PATH": "/usr/bin"], rex: nil, loginPath: nil)
        #expect(noRex["REX_BIN_DIR"] == nil)
        #expect(noRex["PATH"] == "/usr/bin")
    }

    @Test("the router fails without its helper, so the open falls back")
    func missingHelper() async {
        let router = RexRouter(helper: folder.appending(path: "no-such-peep"), rex: RexCLI(executable: nil))
        #expect(await !router.route(URL(filePath: "/tmp/a.md")))
    }

    func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// The setting's store (#134).
@MainActor
@Suite("Rex settings")
struct RexSettingsTests {
    @Test("off by default, persisted under RexOpensClicksInPanes, a non-Bool reads as off")
    func store() throws {
        let throwaway = try ThrowawayDefaults()
        let defaults = throwaway.defaults
        let settings = RexSettings(defaults: defaults, isPersistent: true)
        #expect(!settings.opensClicksInPanes)
        var posted = 0
        let observer = NotificationCenter.default.addObserver(
            forName: RexSettings.didChangeNotification, object: settings, queue: nil
        ) { _ in posted += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        settings.opensClicksInPanes = true
        #expect(defaults.object(forKey: "RexOpensClicksInPanes") as? Bool == true)
        #expect(posted == 1)
        settings.opensClicksInPanes = true
        #expect(posted == 1, "no change, no notification")
        settings.opensClicksInPanes = false
        #expect(defaults.object(forKey: RexSettings.key) == nil, "off removes the key")
        // `peep rex setup` writes the key from outside.
        defaults.set(true, forKey: "RexOpensClicksInPanes")
        #expect(settings.opensClicksInPanes)
        defaults.set("yes", forKey: RexSettings.key)
        #expect(!settings.opensClicksInPanes)
    }

    @Test("in memory without persistence")
    func memory() throws {
        let throwaway = try ThrowawayDefaults()
        let settings = RexSettings(defaults: throwaway.defaults, isPersistent: false)
        settings.opensClicksInPanes = true
        #expect(settings.opensClicksInPanes)
        #expect(throwaway.defaults.object(forKey: RexSettings.key) == nil)
    }
}
