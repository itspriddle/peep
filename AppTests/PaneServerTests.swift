import Darwin
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// The pane socket (M8): a real Unix socket on a temporary path, with a client that
/// speaks the pane protocol.
@MainActor
@Suite("Rex pane server", .serialized, .timeLimit(.minutes(2)))
struct PaneServerTests {
    /// A blocking client socket, used off the main actor.
    final class Client: @unchecked Sendable {
        let descriptor: Int32
        private var reader = PaneFrameReader()
        private var pending: [PaneMessage] = []

        init(path: String) throws {
            descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(path.utf8)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0 else {
                close(descriptor)
                throw CocoaError(.fileReadNoPermission)
            }
            var timeout = timeval(tv_sec: 20, tv_usec: 0)
            setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var noSignal: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        }

        deinit {
            close(descriptor)
        }

        func write(_ data: Data) {
            data.withUnsafeBytes { buffer in
                _ = Darwin.write(descriptor, buffer.baseAddress, buffer.count)
            }
        }

        func send(_ message: PaneMessage) throws {
            write(try PaneFrame.encode(message))
        }

        /// The next message, or nil when the server closed the connection (or 20 s passed).
        func next() throws -> PaneMessage? {
            while pending.isEmpty {
                var buffer = [UInt8](repeating: 0, count: 65536)
                let count = read(descriptor, &buffer, buffer.count)
                guard count > 0 else {
                    return nil
                }
                pending += try reader.read(Data(buffer[0..<count]))
            }
            return pending.removeFirst()
        }

        /// Whether the server closed the connection (reads end of file).
        func isClosedByServer() -> Bool {
            var byte: UInt8 = 0
            return read(descriptor, &byte, 1) == 0
        }
    }

    /// What the end-to-end client got.
    struct Served: Sendable {
        var shown: PaneState?
        var queried: PaneState?
    }

    static func makeServer() throws -> PaneServer {
        let folder = URL(filePath: "/tmp", directoryHint: .isDirectory)
            .appending(path: "peep-pane-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        let server = PaneServer(socketURL: folder.appending(path: "test.sock"))
        try server.start()
        return server
    }

    static func cleanUp(_ server: PaneServer) {
        server.stop()
        try? FileManager.default.removeItem(at: server.socketURL.deletingLastPathComponent())
    }

    @Test("listens in an owner-only folder, on an owner-only socket")
    func permissions() throws {
        let server = try Self.makeServer()
        defer { Self.cleanUp(server) }
        let socketPath = server.socketURL.path(percentEncoded: false)
        let folderPath = server.socketURL.deletingLastPathComponent().path(percentEncoded: false)
        var status = stat()
        #expect(lstat(socketPath, &status) == 0)
        #expect(status.st_mode & S_IFMT == S_IFSOCK)
        #expect(status.st_mode & 0o777 == 0o600)
        #expect(lstat(folderPath, &status) == 0)
        #expect(status.st_mode & 0o777 == 0o700)
        server.stop()
        #expect(lstat(socketPath, &status) != 0, "stopping removes the socket")
    }

    @Test("serves a pane end to end: open, state, queryState")
    func endToEnd() async throws {
        let server = try Self.makeServer()
        defer { Self.cleanUp(server) }
        let files = try PaneTests.makeFiles()
        let path = server.socketURL.path(percentEncoded: false)
        let filePath = files.main.path(percentEncoded: false)
        let open = PaneMessage.open(
            PaneOpen(
                file: filePath, rexBlock: PaneTests.block, rexSession: PaneTests.session, grid: PaneTests.grid,
                theme: PaneTheme(palette: PaneTests.palette, isDark: true), opener: PaneTests.opener))
        let result = try await Task.detached { () throws -> Served in
            let client = try Client(path: path)
            try client.send(open)
            func nextState() throws -> PaneState? {
                while let message = try client.next() {
                    if case .state(let state) = message {
                        return state
                    }
                }
                return nil
            }
            let shown = try nextState()
            try client.send(.queryState)
            return Served(shown: shown, queried: try nextState())
        }.value
        let shown = try #require(result.shown)
        #expect(shown.title == "Main")
        #expect(shown.file == filePath)
        let queried = try #require(result.queried)
        #expect(queried.file == filePath)
        #expect(queried.opener == PaneTests.opener)

        // The client went away (its socket closed with it): the session ends.
        try await PaneTests.waitUntil { server.sessions.isEmpty }
    }

    @Test("lists every connection's pane to any connection, newest first")
    func listPanes() async throws {
        let server = try Self.makeServer()
        defer { Self.cleanUp(server) }
        var changes = 0
        server.onConnectionsChange = { changes += 1 }
        let files = try PaneTests.makeFiles()
        let path = server.socketURL.path(percentEncoded: false)
        let other = "block:01a2682a-a8a2-7680-bc44-c811d12b0000"
        func open(_ file: URL, block: String) -> PaneMessage {
            .open(
                PaneOpen(
                    file: file.path(percentEncoded: false), rexBlock: block, rexSession: PaneTests.session,
                    grid: PaneTests.grid, theme: PaneTheme(isDark: false), opener: PaneTests.opener))
        }
        let first = open(files.main, block: PaneTests.block)
        let second = open(files.other, block: other)
        // Two panes stay open while a third connection asks for the list and closes.
        let clients = try await Task.detached { () throws -> [Client] in
            var clients: [Client] = []
            for message in [first, second] {
                let client = try Client(path: path)
                try client.send(message)
                while let reply = try client.next() {
                    if case .state = reply { break }
                }
                clients.append(client)
                // Distinct openedAt times.
                try await Task.sleep(for: .milliseconds(20))
            }
            return clients
        }.value
        #expect(server.hasConnections)
        let listed = try await Task.detached { () throws -> PaneMessage? in
            let client = try Client(path: path)
            try client.send(.listPanes)
            return try client.next()
        }.value
        guard case .panes(let panes) = listed else {
            Issue.record("Expected panes, got \(String(describing: listed))")
            return
        }
        #expect(panes.map(\.rexBlock) == [other, PaneTests.block])
        #expect(panes.map(\.file) == [files.other, files.main].map { $0.path(percentEncoded: false) })
        #expect(panes.allSatisfy { $0.rexSession == PaneTests.session && $0.opener == PaneTests.opener })
        #expect(panes[0].openedAt > panes[1].openedAt)

        // The lister's connection never shows a pane, and closes; then the panes close too.
        try await PaneTests.waitUntil { server.sessions.count == 2 }
        for client in clients {
            shutdown(client.descriptor, SHUT_RDWR)
        }
        try await PaneTests.waitUntil { !server.hasConnections }
        #expect(changes >= 6, "each of three connections opened and closed")
    }

    @Test(
        "closes the connection on a broken frame",
        arguments: [
            Data([0xFF, 0xFF, 0xFF, 0xFF]),  // over the frame cap
            Data([0, 0, 0, 8]) + Data("not json".utf8),
            Data([0, 0, 0, 2]) + Data("{}".utf8),
        ])
    func brokenFrames(_ bytes: Data) async throws {
        let server = try Self.makeServer()
        defer { Self.cleanUp(server) }
        let path = server.socketURL.path(percentEncoded: false)
        let closed = try await Task.detached {
            let client = try Client(path: path)
            client.write(bytes)
            return client.isClosedByServer()
        }.value
        #expect(closed)
        try await PaneTests.waitUntil { server.sessions.isEmpty }
    }

    @Test("closes the connection on a message only the app sends, after saying why")
    func wrongDirection() async throws {
        let server = try Self.makeServer()
        defer { Self.cleanUp(server) }
        let path = server.socketURL.path(percentEncoded: false)
        let reply = try await Task.detached { () throws -> PaneMessage? in
            let client = try Client(path: path)
            try client.send(.status("hello"))
            return try client.next()
        }.value
        guard case .failure = reply else {
            Issue.record("Expected a failure, got \(String(describing: reply))")
            return
        }
    }

    @Test("replaces a stale socket, but nothing that isn't one")
    func staleSocket() throws {
        let server = try Self.makeServer()
        let url = server.socketURL
        // Simulate a crash: the socket file stays behind.
        let second = PaneServer(socketURL: url)
        try second.start()
        second.stop()
        server.stop()
        try Data("not a socket".utf8).write(to: url)
        let third = PaneServer(socketURL: url)
        #expect(throws: PaneServer.Failure.self) { try third.start() }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
