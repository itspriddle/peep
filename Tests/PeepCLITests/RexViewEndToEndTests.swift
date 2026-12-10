import Darwin
import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

/// `peep rex view` end to end (#133): the built binary in a pseudo-terminal, against a fake
/// terminal (answers the queries, records the graphics commands) and a fake app on a socket
/// (`PEEP_TEST_PANE_SOCKET`, Debug builds) that serves one page of tiles. Their shared memory is
/// never created: the client only passes the names on to the terminal.
@Suite("peep rex view end to end", .serialized)
struct RexViewEndToEndTests {
    @Test("opens, draws tiles, scrolls, and restores the terminal on q")
    func session() throws {
        let folder = try TempFolder()
        let markdown = folder.url.appending(path: "doc.md")
        try "# Hello\n".write(to: markdown, atomically: true, encoding: .utf8)
        let socketPath = "/tmp/peep-test-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
        let app = try FakePaneApp(path: socketPath)
        defer { app.stop() }

        let terminal = try PseudoTerminal(rows: 20, columns: 40, pixelWidth: 640, pixelHeight: 660)
        let process = Process()
        process.executableURL = CLIBinary.url
        process.arguments = ["rex", "view", markdown.path(percentEncoded: false)]
        var environment = ProcessInfo.processInfo.environment
        environment["PEEP_TEST_PANE_SOCKET"] = socketPath
        environment["PEEP_TEST_PANE_SCALE"] = "2"
        process.environment = environment
        let child = FileHandle(fileDescriptor: terminal.child, closeOnDealloc: false)
        process.standardInput = child
        process.standardOutput = child
        process.standardError = child
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        // The queries end with device attributes: answer them as Rex did.
        try terminal.waitFor("\u{1B}[c")
        terminal.send(
            "\u{1B}]10;rgb:8383/9494/9696\u{1B}\\\u{1B}]11;rgb:0000/2b2b/3636\u{1B}\\\u{1B}[?997;1n\u{1B}[?62;22c")

        let open = try app.waitForOpen()
        #expect(open.file == markdown.path(percentEncoded: false))
        #expect(open.size == PaneSize(pixelWidth: 640, pixelHeight: 19 * 33, scale: 2))
        #expect(open.theme.palette?.background == ThemeColor(0x00_2B_36))

        // The app's first tile arrives as a kitty transmit of its shared memory, then a placement.
        let transmitted = try terminal.waitFor("a=p,q=1,i=16777216,p=1,x=0,y=0,w=640,h=627")
        let name = try #require(app.tileNames.first)
        #expect(transmitted.contains("t=s,i=16777216,s=640,v=1024"))
        #expect(transmitted.contains(Data(name.utf8).base64EncodedString()))

        terminal.send("j")
        try terminal.waitFor("i=16777216,p=1,x=0,y=66,")
        terminal.send("q")
        let ending = try terminal.waitFor("\u{1B}[?1049l")
        #expect(ending.contains("a=d,q=1,d=I,i=16777216"), "the images are deleted")
        #expect(ending.contains("\u{1B}[?1000l"))
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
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

/// A fake Peep.app: accepts one pane, answers `open` with a 3000 px page, and each
/// `requestTiles` with a tile.
private final class FakePaneApp: @unchecked Sendable {
    private let listener: Int32
    private let path: String
    private let lock = NSLock()
    private var opened: PaneOpen?
    private var names: [String] = []
    private var running = true

    var tileNames: [String] { lock.withLock { names } }

    init(path: String) throws {
        self.path = path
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
        close(listener)
        unlink(path)
    }

    func waitForOpen() throws -> PaneOpen {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let opened = lock.withLock({ opened }) {
                return opened
            }
            usleep(20_000)
        }
        Issue.record("the pane never sent open")
        throw CancellationError()
    }

    private func serve() {
        let connection = accept(listener, nil, nil)
        guard connection >= 0 else { return }
        defer { close(connection) }
        var reader = PaneFrameReader()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while lock.withLock({ running }) {
            let count = read(connection, &buffer, buffer.count)
            guard count > 0, let messages = try? reader.read(Data(buffer.prefix(count))) else { return }
            for message in messages {
                for reply in respond(to: message) {
                    guard let frame = try? PaneFrame.encode(reply) else { continue }
                    _ = frame.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
                }
            }
        }
    }

    private func respond(to message: PaneMessage) -> [PaneMessage] {
        switch message {
        case .open(let open):
            lock.withLock { opened = open }
            return [
                .document(
                    PaneDocument(
                        generation: 1, pixelWidth: open.size.pixelWidth, pixelHeight: 3000, file: open.file,
                        title: "Hello", top: 0))
            ]
        case .requestTiles(let request):
            let width = 640
            let height = request.bottom - request.top
            let name = "/peeptest\(getpid())-\(request.top / PaneConversation.tileHeight)"
            lock.withLock { names.append(name) }
            return [
                .tile(
                    PaneTile(
                        generation: request.generation, top: request.top, width: width, height: height,
                        sharedMemoryName: name, links: []))
            ]
        default:
            return []
        }
    }
}
