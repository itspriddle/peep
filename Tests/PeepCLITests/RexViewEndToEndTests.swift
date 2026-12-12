import Darwin
import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

/// `peep rex view` end to end (M8): the built binary in a pseudo-terminal, against a fake
/// terminal (answers the queries) and a fake app on a socket (`PEEP_TEST_PANE_SOCKET`, Debug
/// builds) that records what the pane sends.
@Suite("peep rex view end to end", .serialized)
struct RexViewEndToEndTests {
    static let block = "block:01a26768-c7ad-7e86-b8cd-39949f6cd895"
    static let session = "session:01a25de3-9cf4-741e-a7f2-e4c0eba7700c"

    /// The terminal's answers to the opening queries.
    static let answers =
        "\u{1B}]10;rgb:8383/9494/9696\u{1B}\\\u{1B}]11;rgb:0000/2b2b/3636\u{1B}\\\u{1B}[?997;1n\u{1B}[?62;22c"

    /// Each mode `TerminalModes.enter` turned on, turned back off.
    static let restored = ["\u{1B}[<u", "\u{1B}[?2031l", "\u{1B}[?2048l", "\u{1B}[?7h", "\u{1B}[?25h", "\u{1B}[?1049l"]

    @Test("opens over its Rex pane, forwards keys, and restores the terminal on q")
    func session() throws {
        let run = try RexViewRun()
        defer { run.stop() }

        // The queries end with device attributes; the screen says what's happening.
        try run.terminal.waitFor("\u{1B}[c")
        try run.terminal.waitFor("Opening doc.md…")
        run.terminal.send(Self.answers)

        let open = try run.app.waitForOpen()
        #expect(open.file == run.markdown.path(percentEncoded: false))
        #expect(open.rexBlock == Self.block)
        #expect(open.rexSession == Self.session)
        #expect(open.grid == PaneGrid(columns: 40, rows: 20, cellWidth: 16, cellHeight: 33))
        #expect(open.theme.palette?.background == ThemeColor(0x00_2B_36))

        // The app's state names the title in the status line, on the last row.
        try run.terminal.waitFor("\u{1B}[20;1H\u{1B}[0;7m Hello")

        run.terminal.send("j")
        try run.app.waitForCommand(.scroll(.lineDown))
        run.terminal.send("\u{1B}[102;5u")
        try run.app.waitForCommand(.scroll(.pageDown))
        run.terminal.send("/hel\r")
        try run.app.waitForCommand(.find("hel"))
        run.terminal.send("q")
        let ending = try run.terminal.waitFor("\u{1B}[?1049l")
        for mode in Self.restored {
            #expect(ending.contains(mode), "\(mode.debugDescription)")
        }
        #expect(try run.waitForExit() == 0)
    }

    @Test("shows the app's overlay reason and status, and tells it the new grid after a resize")
    func screenAndResize() throws {
        let run = try RexViewRun(overlayOnOpen: PaneOverlay(isShown: false, reason: "Switch to the pane's Rex window."))
        defer { run.stop() }
        try run.terminal.waitFor("\u{1B}[c")
        run.terminal.send(Self.answers)
        _ = try run.app.waitForOpen()
        try run.terminal.waitFor("\u{1B}[2;3H\u{1B}[2mSwitch to the pane's Rex window.")

        run.app.send(.status("https://peep.now/\u{1B}[31m"))
        try run.terminal.waitFor("\u{1B}[20;1H\u{1B}[0;7m https://peep.now/ [31m")

        run.terminal.resize(rows: 30, columns: 50, pixelWidth: 800, pixelHeight: 990)
        kill(run.process.processIdentifier, SIGWINCH)
        try run.terminal.waitFor("\u{1B}[30;1H\u{1B}[0;7m")
        let grid = try run.app.waitForResize()
        #expect(grid == PaneGrid(columns: 50, rows: 30, cellWidth: 16, cellHeight: 33))

        run.app.send(.overlay(PaneOverlay(isShown: true)))
        run.app.send(.failure("Reload failed."))
        try run.terminal.waitFor(" Reload failed.")
        #expect(run.process.isRunning, "a failure after the first page is only a status")
        run.terminal.send("\u{1B}[99;5u")
        try run.terminal.waitFor("\u{1B}[?1049l")
        #expect(try run.waitForExit() == 0)
    }

    @Test("restores the terminal and says so when the app closes the pane")
    func appCloses() throws {
        let run = try RexViewRun()
        defer { run.stop() }
        try run.terminal.waitFor("\u{1B}[c")
        run.terminal.send(Self.answers)
        _ = try run.app.waitForOpen()
        try run.terminal.waitFor(" Hello")
        run.app.closeConnection()
        let ending = try run.terminal.waitFor("peep: Peep closed the pane")
        for mode in Self.restored {
            #expect(ending.contains(mode), "\(mode.debugDescription)")
        }
        #expect(try run.waitForExit() == ExitStatus.unavailable)
    }

    @Test("an app failure before the first page restores the terminal, prints it, and exits nonzero")
    func failureBeforeState() throws {
        let run = try RexViewRun(failOnOpen: "doc.md isn't Markdown Peep can read.")
        defer { run.stop() }
        try run.terminal.waitFor("\u{1B}[c")
        run.terminal.send(Self.answers)
        let ending = try run.terminal.waitFor("peep: doc.md isn't Markdown Peep can read.")
        #expect(ending.contains("\u{1B}[?1049l"))
        #expect(try run.waitForExit() == ExitStatus.unavailable)
    }

    @Test("restores the terminal on SIGTERM and exits with the signal's status")
    func terminated() throws {
        let run = try RexViewRun()
        defer { run.stop() }
        try run.terminal.waitFor("\u{1B}[c")
        run.terminal.send(Self.answers)
        _ = try run.app.waitForOpen()
        try run.terminal.waitFor(" Hello")
        kill(run.process.processIdentifier, SIGTERM)
        let ending = try run.terminal.waitFor("\u{1B}[?1049l")
        for mode in Self.restored {
            #expect(ending.contains(mode), "\(mode.debugDescription)")
        }
        #expect(try run.waitForExit() == 128 + SIGTERM)
    }

    @Test("refuses to run outside a Rex pane")
    func outsideRex() throws {
        let run = try RexViewRun(inRex: false)
        defer { run.stop() }
        try run.terminal.waitFor("peep: peep rex view runs in a Rex pane (REX_BLOCK isn't set")
        #expect(try run.waitForExit() == ExitStatus.usage)

        var environment = ProcessInfo.processInfo.environment
        environment["REX_BLOCK"] = nil
        environment["REX_SESSION"] = nil
        #expect(RexViewCommand.rexPane(environment: environment) { _, _ in Self.session } == nil)
        environment["REX_BLOCK"] = Self.block
        environment["REX_SESSION"] = Self.session
        #expect(RexViewCommand.rexPane(environment: environment) == RexPaneID(block: Self.block, session: Self.session))
        // Rex sets REX_SESSION only for interactive shells: then Rex is asked.
        environment["REX_SESSION"] = nil
        #expect(
            RexViewCommand.rexPane(environment: environment) { block, _ in block == Self.block ? Self.session : nil }
                == RexPaneID(block: Self.block, session: Self.session))
        #expect(RexViewCommand.rexPane(environment: environment) { _, _ in nil } == nil)
        #expect(RexViewCommand.rexPane(environment: environment) { _, _ in "not-a-session" } == nil)
    }
}

/// `peep rex view doc.md` in a pseudo-terminal of 20 by 40 cells (16 by 33 pixels each), in a
/// Rex pane, against a `FakePaneApp`.
private final class RexViewRun {
    let folder: TempFolder
    let markdown: URL
    let app: FakePaneApp
    let terminal: PseudoTerminal
    let process = Process()

    init(overlayOnOpen: PaneOverlay = PaneOverlay(isShown: true), failOnOpen: String? = nil, inRex: Bool = true) throws
    {
        folder = try TempFolder()
        markdown = folder.url.appending(path: "doc.md")
        try "# Hello\n".write(to: markdown, atomically: true, encoding: .utf8)
        let socketPath = "/tmp/peep-test-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
        app = try FakePaneApp(path: socketPath, overlayOnOpen: overlayOnOpen, failOnOpen: failOnOpen)
        terminal = try PseudoTerminal(rows: 20, columns: 40, pixelWidth: 640, pixelHeight: 660)
        process.executableURL = CLIBinary.url
        process.arguments = ["rex", "view", markdown.path(percentEncoded: false)]
        var environment = ProcessInfo.processInfo.environment
        environment["PEEP_TEST_PANE_SOCKET"] = socketPath
        environment["REX_BLOCK"] = inRex ? RexViewEndToEndTests.block : nil
        environment["REX_SESSION"] = inRex ? RexViewEndToEndTests.session : nil
        process.environment = environment
        let child = FileHandle(fileDescriptor: terminal.child, closeOnDealloc: false)
        process.standardInput = child
        process.standardOutput = child
        process.standardError = child
        try process.run()
    }

    /// The exit status, waiting up to 10 s.
    func waitForExit() throws -> Int32 {
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning, Date() < deadline {
            usleep(20_000)
        }
        guard !process.isRunning else {
            Issue.record("peep rex view didn't exit")
            throw CancellationError()
        }
        return process.terminationStatus
    }

    func stop() {
        if process.isRunning {
            process.terminate()
        }
        app.stop()
    }
}

/// A pseudo-terminal pair with a size in cells and pixels.
private final class PseudoTerminal {
    let parent: Int32
    let child: Int32
    private var received = ""

    init(rows: Int, columns: Int, pixelWidth: Int, pixelHeight: Int) throws {
        var parent: Int32 = 0
        var child: Int32 = 0
        var size = winsize(
            ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: UInt16(pixelWidth),
            ws_ypixel: UInt16(pixelHeight))
        guard openpty(&parent, &child, nil, nil, &size) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        self.parent = parent
        self.child = child
    }

    deinit {
        close(parent)
        close(child)
    }

    func send(_ text: String) {
        _ = text.withCString { write(parent, $0, strlen($0)) }
    }

    /// Changes the size (`TIOCSWINSZ`); the caller sends `SIGWINCH`, as the child isn't the
    /// terminal's foreground process group.
    func resize(rows: Int, columns: Int, pixelWidth: Int, pixelHeight: Int) {
        var size = winsize(
            ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: UInt16(pixelWidth),
            ws_ypixel: UInt16(pixelHeight))
        _ = ioctl(parent, TIOCSWINSZ, &size)
    }

    /// Reads until `marker` appears (or 10 s pass); returns what arrived since the last match.
    @discardableResult
    func waitFor(_ marker: String) throws -> String {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let range = received.range(of: marker) {
                let text = String(received[..<range.upperBound])
                received.removeSubrange(..<range.upperBound)
                return text
            }
            var descriptor = pollfd(fd: parent, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 100) > 0 else { continue }
            var buffer = [UInt8](repeating: 0, count: 65536)
            let count = read(parent, &buffer, buffer.count)
            if count > 0 {
                received += String(bytes: buffer.prefix(count), encoding: .utf8) ?? ""
            }
        }
        Issue.record("timed out waiting for \(marker.debugDescription); got \(received.suffix(400).debugDescription)")
        throw CancellationError()
    }
}

/// A fake Peep.app: accepts one pane, answers `open` with a `state` and an `overlay` (or a
/// `failure`), records the commands and resizes it gets, and sends or closes on request.
private final class FakePaneApp: @unchecked Sendable {
    private let listener: Int32
    private let path: String
    private let overlayOnOpen: PaneOverlay
    private let failOnOpen: String?
    private let lock = NSLock()
    private var connection: Int32 = -1
    private var opened: PaneOpen?
    private var commands: [PaneCommand] = []
    private var resizes: [PaneGrid] = []
    private var running = true

    init(path: String, overlayOnOpen: PaneOverlay, failOnOpen: String?) throws {
        self.path = path
        self.overlayOnOpen = overlayOnOpen
        self.failOnOpen = failOnOpen
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(listener, 1) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        Thread { self.serve() }.start()
    }

    func stop() {
        lock.withLock { running = false }
        closeConnection()
        close(listener)
        unlink(path)
    }

    /// Hangs up on the pane, as the app does when it quits.
    func closeConnection() {
        lock.withLock {
            if connection >= 0 {
                shutdown(connection, SHUT_RDWR)
            }
        }
    }

    func send(_ message: PaneMessage) {
        guard let frame = try? PaneFrame.encode(message) else {
            Issue.record("can't encode \(message)")
            return
        }
        lock.withLock {
            _ = frame.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
        }
    }

    func waitForOpen() throws -> PaneOpen {
        try waitUntil("the pane never sent open") { lock.withLock { opened } }
    }

    func waitForCommand(_ command: PaneCommand) throws {
        _ = try waitUntil("the pane never sent \(command)") {
            lock.withLock { commands.contains(command) ? true : nil }
        }
    }

    func waitForResize() throws -> PaneGrid {
        try waitUntil("the pane never sent resize") { lock.withLock { resizes.last } }
    }

    private func waitUntil<T>(_ failure: String, _ value: () -> T?) throws -> T {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let value = value() {
                return value
            }
            usleep(20_000)
        }
        Issue.record(Comment(rawValue: failure))
        throw CancellationError()
    }

    private func serve() {
        let accepted = accept(listener, nil, nil)
        guard accepted >= 0 else { return }
        lock.withLock { connection = accepted }
        defer {
            lock.withLock {
                close(connection)
                connection = -1
            }
        }
        var reader = PaneFrameReader()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while lock.withLock({ running }) {
            let count = read(accepted, &buffer, buffer.count)
            guard count > 0, let messages = try? reader.read(Data(buffer.prefix(count))) else { return }
            for message in messages {
                for reply in respond(to: message) {
                    send(reply)
                }
            }
        }
    }

    private func respond(to message: PaneMessage) -> [PaneMessage] {
        switch message {
        case .open(let open):
            lock.withLock { opened = open }
            if let failOnOpen {
                return [.failure(failOnOpen)]
            }
            return [
                .state(PaneState(file: open.file, title: "Hello", openedAt: 0, opener: nil)),
                .overlay(overlayOnOpen),
            ]
        case .command(let command):
            lock.withLock { commands.append(command) }
            return []
        case .resize(let grid):
            lock.withLock { resizes.append(grid) }
            return []
        default:
            return []
        }
    }
}
