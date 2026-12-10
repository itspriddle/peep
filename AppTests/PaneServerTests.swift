import Darwin
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// The pane socket (M8, #132): a real Unix socket on a temporary path, with a client that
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
        var document: PaneDocument?
        var tile: PaneTile?
        var state: PaneState?
        var isReadable = false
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

    @Test("serves a pane end to end: open, document, tile, state")
    func endToEnd() async throws {
        let server = try Self.makeServer()
        defer { Self.cleanUp(server) }
        let files = try PaneTests.makeFiles()
        let path = server.socketURL.path(percentEncoded: false)
        let filePath = files.main.path(percentEncoded: false)
        let open = PaneMessage.open(
            PaneOpen(
                file: filePath, size: PaneTests.size, theme: PaneTheme(palette: PaneTests.palette, isDark: true),
                opener: "block:caller"))
        let result = try await Task.detached { () throws -> Served in
            let client = try Client(path: path)
            try client.send(open)
            var document: PaneDocument?
            while document == nil, let message = try client.next() {
                if case .document(let received) = message {
                    document = received
                }
            }
            guard let document else {
                return Served()
            }
            try client.send(.requestTiles(PaneTileRequest(generation: document.generation, top: 0, bottom: 1024)))
            var tile: PaneTile?
            while tile == nil, let message = try client.next() {
                if case .tile(let received) = message {
                    tile = received
                }
            }
            try client.send(.queryState)
            var state: PaneState?
            while state == nil, let message = try client.next() {
                if case .state(let received) = message {
                    state = received
                }
            }
            let readable = tile.map { SharedMemory.read(name: $0.sharedMemoryName, count: 800 * 1024 * 4) != nil }
            return Served(document: document, tile: tile, state: state, isReadable: readable ?? false)
        }.value
        let document = try #require(result.document)
        #expect(document.title == "Main")
        let tile = try #require(result.tile)
        #expect(tile.width == 800 && tile.height == 1024)
        #expect(result.isReadable, "the tile's pixels are in shared memory")
        let state = try #require(result.state)
        #expect(state.file == filePath)
        #expect(state.opener == "block:caller")

        // The client went away (its socket closed with it): the session ends.
        try await PaneTests.waitUntil { server.sessions.isEmpty }
        #expect(!SharedMemory.exists(name: tile.sharedMemoryName))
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
