import Darwin
import Foundation
import PeepCore

/// Where `peep rex view` connects (M8): a Unix socket at
/// `PaneConversation.socketURL(home:app:)`, in a folder only the user can enter (0700), the
/// socket itself 0600, and every connection's peer checked to be the same user
/// (`getpeereid`). Each connection gets its own `PaneSession`.
///
/// Started by `AppDelegate` (never while hosting unit tests: tests start their own on a
/// temporary path).
@MainActor
final class PaneServer {
    let socketURL: URL
    private let makeSession: @MainActor (PaneConnection) -> PaneSession
    private var listener: Int32 = -1
    private var acceptSource: (any DispatchSourceRead)?
    private var connections: [ObjectIdentifier: (connection: PaneConnection, session: PaneSession)] = [:]

    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    init(
        socketURL: URL, placing: any PanePlacing = NoPanePlacing(),
        makeSession: (@MainActor (PaneConnection) -> PaneSession)? = nil
    ) {
        self.socketURL = socketURL
        self.makeSession =
            makeSession ?? { connection in
                PaneSession(
                    placing: placing,
                    send: { [weak connection] in connection?.send($0) },
                    disconnect: { [weak connection] in connection?.closeWhenSent() })
            }
    }

    /// This app's server: the socket for `Bundle.main`'s path in the user's home, with panes
    /// placed by following the real Rex (`RexLayoutTracker`, idle until a pane opens).
    static func forThisApp() -> PaneServer {
        PaneServer(
            socketURL: PaneConversation.socketURL(
                home: FileManager.default.homeDirectoryForCurrentUser, app: Bundle.main.bundleURL),
            placing: RexLayoutTracker(environment: .live()))
    }

    /// The sessions of open connections (for tests).
    var sessions: [PaneSession] { connections.values.map(\.session) }

    /// Whether any client is connected (a pane, or `peep rex open` asking for the list).
    var hasConnections: Bool { !connections.isEmpty }

    /// Called after a connection opens or closes (`PaneIdleQuit`, for a pane-only launch).
    var onConnectionsChange: (@MainActor () -> Void)?

    /// Every open pane, for `listPanes`: newest first, as many as fit one message.
    func panesMessage() -> PaneMessage {
        .panes(listing: connections.values.compactMap(\.session.summary))
    }

    /// Starts listening. Replaces a socket left by an earlier run.
    func start() throws {
        guard listener < 0 else {
            return
        }
        let path = socketURL.path(percentEncoded: false)
        guard path.utf8.count <= PaneConversation.maximumSocketPath else {
            throw Failure(description: "The socket path is too long: \(path)")
        }
        try prepareFolder(socketURL.deletingLastPathComponent())
        var status = stat()
        if lstat(path, &status) == 0 {
            guard status.st_mode & S_IFMT == S_IFSOCK else {
                throw Failure(description: "Something other than a socket is at \(path)")
            }
            Darwin.unlink(path)
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw Failure(description: "socket: \(String(cString: strerror(errno)))")
        }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        do {
            try bind(descriptor, to: path)
            chmod(path, 0o600)
            guard listen(descriptor, 16) == 0 else {
                throw Failure(description: "listen: \(String(cString: strerror(errno)))")
            }
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        } catch {
            Darwin.close(descriptor)
            throw error
        }
        listener = descriptor
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.acceptConnections()
            }
        }
        source.setCancelHandler {
            Darwin.close(descriptor)
        }
        source.resume()
        acceptSource = source
    }

    /// Stops listening, removes the socket, and ends every pane.
    func stop() {
        guard listener >= 0 else {
            return
        }
        acceptSource?.cancel()
        acceptSource = nil
        listener = -1
        Darwin.unlink(socketURL.path(percentEncoded: false))
        for (connection, _) in connections.values {
            connection.close()
        }
        connections.removeAll()
    }

    private func acceptConnections() {
        while true {
            let descriptor = accept(listener, nil, nil)
            guard descriptor >= 0 else {
                return
            }
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
            var noSignal: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            var user = uid_t()
            var group = gid_t()
            guard getpeereid(descriptor, &user, &group) == 0, user == getuid() else {
                Darwin.close(descriptor)
                continue
            }
            open(PaneConnection(descriptor: descriptor))
        }
    }

    private func open(_ connection: PaneConnection) {
        let session = makeSession(connection)
        let key = ObjectIdentifier(connection)
        connections[key] = (connection, session)
        connection.onMessage = { [weak self, weak session, weak connection] message in
            if case .listPanes = message {
                // About every connection's pane, so the server answers it, not the session.
                guard let self, let connection else {
                    return
                }
                connection.send(panesMessage())
                return
            }
            session?.handle(message)
        }
        connection.onClose = { [weak self] in
            guard let self, let entry = connections.removeValue(forKey: key) else {
                return
            }
            entry.session.end()
            onConnectionsChange?()
        }
        connection.start()
        onConnectionsChange?()
    }

    /// Creates `folder` if needed and makes sure it is a directory of this user's, not a link,
    /// mode 0700.
    private func prepareFolder(_ folder: URL) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = folder.path(percentEncoded: false)
        var status = stat()
        guard lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR, status.st_uid == getuid() else {
            throw Failure(description: "\(path) isn't a folder of this user's")
        }
        chmod(path, 0o700)
    }

    private func bind(_ descriptor: Int32, to path: String) throws {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            throw Failure(description: "bind: \(String(cString: strerror(errno)))")
        }
    }
}
