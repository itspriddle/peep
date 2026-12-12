import AppKit
import Darwin
import Foundation
import PeepCore

/// The pane's connection to Peep.app (#133): a Unix socket at `PaneConversation.socketURL`,
/// carrying `PaneFrame`s.
final class PaneConnection {
    let descriptor: Int32
    private var reader = PaneFrameReader()

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    /// Connects to the socket at `path`; nil when nothing listens there (no socket, or a stale
    /// one).
    static func connect(to path: String) throws(CLIError) -> PaneConnection? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw CLIError("the socket path is too long: \(path)", status: ExitStatus.unavailable)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw CLIError.posix("socket", errno, status: ExitStatus.unavailable)
        }
        var noSigPipe: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            close(descriptor)
            if code == ENOENT || code == ECONNREFUSED {
                return nil
            }
            throw CLIError.posix(path, code, status: ExitStatus.unavailable)
        }
        return PaneConnection(descriptor: descriptor)
    }

    /// The app's end of the connection is gone.
    struct Closed: Error {}

    /// Sends `message`. Throws `Closed` when the app is gone, or the protocol's error for a
    /// message outside its bounds.
    func send(_ message: PaneMessage) throws {
        let frame = try PaneFrame.encode(message)
        var remaining = frame[...]
        while !remaining.isEmpty {
            let written = remaining.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if written < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw Closed()
            }
            remaining = remaining.dropFirst(written)
        }
    }

    /// The messages that arrived (after `poll` said so); nil when the app closed the connection.
    func receive() throws -> [PaneMessage]? {
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                return try reader.read(Data(buffer.prefix(count)))
            }
            if count < 0, errno == EINTR { continue }
            return nil
        }
    }

    /// Connects to the app at `app`, launching it hidden (`PaneConversation.launchArguments`)
    /// when nothing listens, and waiting up to `PaneConversation.launchTimeout` for it.
    static func connect(toAppAt app: URL, home: URL) async throws(CLIError) -> PaneConnection {
        let path = PaneConversation.socketURL(home: home, app: app).path(percentEncoded: false)
        if let connection = try connect(to: path) {
            return connection
        }
        do {
            try await launchHidden(app)
        } catch {
            throw CLIError(
                "couldn't open \(app.path(percentEncoded: false)): \(error.localizedDescription)",
                status: ExitStatus.unavailable)
        }
        let deadline = ContinuousClock.now + PaneConversation.launchTimeout
        while ContinuousClock.now < deadline {
            if let connection = try connect(to: path) {
                return connection
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw CLIError(
            "\(app.lastPathComponent) didn't answer; update Peep, or quit it and try again",
            status: ExitStatus.unavailable)
    }

    /// Launches `app` without activating it or adding to recent items. A running copy is left
    /// alone (it listens already, unless it's too old to).
    private static func launchHidden(_ app: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = PaneConversation.launchArguments
        if case .launchServices(let createsNewInstance) = AppLocator.runningTarget(for: app) {
            configuration.createsNewApplicationInstance = createsNewInstance
        }
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}
