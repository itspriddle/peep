import Foundation
import PeepCore

/// Runs Rex's command line tool (M8). `RexCLI` is the real one; tests use a fake.
protocol RexRunning: Sendable {
    /// Runs `rex` with `arguments` and returns its standard output, or nil when it couldn't run,
    /// failed, or took longer than `timeout` (it's stopped then).
    func run(_ arguments: [String], timeout: Duration) async -> Data?
    /// `rex events --all --json`, one line at a time. The stream ends when the process exits;
    /// cancelling the iteration stops the process.
    func events() -> AsyncStream<Data>
    /// Whether there's a `rex` to run (when a run fails, whether it's missing or not answering).
    func isInstalled() async -> Bool
}

extension RexRunning {
    /// `session.view` for `session`.
    func sessionView(_ session: String) async -> RexSessionView? {
        guard let parameters = try? JSONEncoder().encode(["session_id": session]),
            let json = String(bytes: parameters, encoding: .utf8),
            let data = await run(["api", "call", "session.view", json], timeout: .seconds(2))
        else {
            return nil
        }
        return try? RexSessionView(json: data)
    }

    /// `block call size` for `block` in `session`.
    func blockSize(_ block: String, session: String) async -> RexBlockSize? {
        guard let data = await run(["block", "call", "-s", session, "-b", block, "size"], timeout: .seconds(2)) else {
            return nil
        }
        return try? RexBlockSize(json: data)
    }
}

/// Runs `rex` by absolute path: the copy Rex's app installs, else the first `rex` on the reader's
/// login shell `PATH` (a GUI app's own `PATH` has only the system's folders). The path is looked
/// up once, on first use. Nothing from a document or a pane reaches the arguments but block and
/// session ids, which `PaneMessage.validate()` checked.
actor RexCLI: RexRunning {
    /// Rex's own copy, inside its server app.
    static var bundledExecutable: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(
            path: "Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/"
                + "Rex Server.app/Contents/MacOS/rex",
            directoryHint: .notDirectory)
    }

    private var located: Bool
    private var executable: URL?

    /// Finds `rex` on first use.
    init() {
        located = false
    }

    /// Runs `executable` (tests: a script standing in for `rex`).
    init(executable: URL?) {
        self.executable = executable
        located = true
    }

    /// The executable, or nil when there isn't one.
    func executableURL() async -> URL? {
        if !located {
            executable = await Self.locate()
            located = true
        }
        return executable
    }

    static func locate() async -> URL? {
        let bundled = bundledExecutable
        if FileManager.default.isExecutableFile(atPath: bundled.path(percentEncoded: false)) {
            return bundled
        }
        for folder in await LoginShellPath.folders() ?? [] where folder.hasPrefix("/") {
            let candidate = URL(filePath: folder, directoryHint: .isDirectory).appending(path: "rex")
            if FileManager.default.isExecutableFile(atPath: candidate.path(percentEncoded: false)) {
                return candidate
            }
        }
        return nil
    }

    func isInstalled() async -> Bool {
        await executableURL() != nil
    }

    nonisolated func run(_ arguments: [String], timeout: Duration) async -> Data? {
        guard let executable = await executableURL() else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.runNow(executable, arguments, timeout: timeout))
            }
        }
    }

    private static func runNow(_ executable: URL, _ arguments: [String], timeout: Duration) -> Data? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            return nil
        }
        let timer = DispatchWorkItem { process.terminate() }
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return nil
        }
        return data
    }

    nonisolated func events() -> AsyncStream<Data> {
        AsyncStream { continuation in
            let stream = EventStream(continuation: continuation)
            let task = Task {
                guard let executable = await executableURL() else {
                    continuation.finish()
                    return
                }
                stream.start(executable)
            }
            continuation.onTermination = { _ in
                task.cancel()
                stream.stop()
            }
        }
    }
}

/// The `rex events` process behind `RexCLI.events()`: splits its output into lines.
private final class EventStream: @unchecked Sendable {
    private let process = Process()
    private let continuation: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private var buffer = Data()

    /// A line longer than this is dropped (an event is a few hundred bytes).
    private static let maximumLine = 1 << 20

    private var isStopped = false

    init(continuation: AsyncStream<Data>.Continuation) {
        self.continuation = continuation
    }

    /// Starts `rex events`, unless the stream already ended.
    func start(_ executable: URL) {
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["events", "--all", "--json"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                self?.received(data)
            }
        }
        process.terminationHandler = { [continuation] _ in
            output.fileHandleForReading.readabilityHandler = nil
            continuation.finish()
        }
        lock.lock()
        defer { lock.unlock() }
        guard !isStopped else {
            output.fileHandleForReading.readabilityHandler = nil
            return
        }
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            continuation.finish()
        }
    }

    /// Stops the process (the stream ended or its reader stopped).
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        isStopped = true
        if process.isRunning {
            process.terminate()
        }
    }

    private func received(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer[buffer.startIndex..<newline]
            if !line.isEmpty {
                lines.append(Data(line))
            }
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        if buffer.count > Self.maximumLine {
            buffer.removeAll()
        }
        lock.unlock()
        for line in lines {
            continuation.yield(line)
        }
    }
}
