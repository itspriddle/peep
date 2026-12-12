import Darwin
import Dispatch
import Foundation
import PeepCore

/// Runs a `PaneViewer` (#133): polls the terminal, the app's connection, and a pipe that signals
/// write to, feeds the viewer, and carries out its output, until it quits. The terminal is
/// restored on every way out, including Ctrl-C (a key in raw mode), `SIGTERM`, and `SIGHUP`.
final class PaneRunLoop {
    private let terminal: TerminalSession
    private let connection: PaneConnection
    private var viewer: PaneViewer
    private var parser = TerminalInputParser()
    private let signalPipe: (read: Int32, write: Int32)
    private var signalSources: [any DispatchSourceSignal] = []

    init(terminal: TerminalSession, connection: PaneConnection, viewer: PaneViewer) throws(CLIError) {
        self.terminal = terminal
        self.connection = connection
        self.viewer = viewer
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else {
            throw CLIError.posix("pipe", errno, status: ExitStatus.software)
        }
        signalPipe = (fds[0], fds[1])
    }

    deinit {
        close(signalPipe.read)
        close(signalPipe.write)
    }

    /// Runs until the viewer quits, and restores the terminal; how it quit (the caller prints a
    /// failure's message, now that the terminal is back).
    func run() -> PaneViewer.Quit {
        installSignals()
        defer { removeSignals() }
        if let quit = carryOut(viewer.start(now: now())) {
            return finish(quit)
        }
        while true {
            let timeout = viewer.deadlines.next.map { max(Int32(($0 - now()) * 1000) + 1, 0) } ?? -1
            var fds = [
                pollfd(fd: terminal.input, events: Int16(POLLIN), revents: 0),
                pollfd(fd: connection.descriptor, events: Int16(POLLIN), revents: 0),
                pollfd(fd: signalPipe.read, events: Int16(POLLIN), revents: 0),
            ]
            if poll(&fds, nfds_t(fds.count), timeout) < 0 {
                if errno == EINTR { continue }
                return finish(.failure("poll: \(String(cString: strerror(errno)))"))
            }
            let quit =
                (fds[2].revents != 0 ? signalled() : nil)
                ?? (fds[0].revents != 0 ? terminalInput() : nil)
                ?? (fds[1].revents != 0 ? appInput() : nil)
                ?? carryOut(viewer.tick(now: now(), parser: &parser))
            if let quit {
                return finish(quit)
            }
        }
    }

    /// A signal arrived: a resize, or the end.
    private func signalled() -> PaneViewer.Quit? {
        var number: Int32 = 0
        guard read(signalPipe.read, &number, MemoryLayout<Int32>.size) == MemoryLayout<Int32>.size else {
            return nil
        }
        guard number == SIGWINCH else {
            return .signalled(number)
        }
        guard let geometry = terminal.geometry() else {
            return nil
        }
        let event = TerminalEvent.resize(
            rows: geometry.rows, columns: geometry.columns, pixelHeight: geometry.pixelHeight,
            pixelWidth: geometry.pixelWidth)
        return carryOut(viewer.receive([event], pending: parser.isPending, now: now()))
    }

    /// Keys and replies from the terminal; its end ends the viewer.
    private func terminalInput() -> PaneViewer.Quit? {
        guard let bytes = terminal.read() else {
            return .normal
        }
        let events = parser.read(bytes)
        return carryOut(viewer.receive(events, pending: parser.isPending, now: now()))
    }

    /// Messages from the app.
    private func appInput() -> PaneViewer.Quit? {
        let messages: [PaneMessage]?
        do {
            messages = try connection.receive()
        } catch {
            return .failure("Peep sent something unexpected (\(error)); closing the pane")
        }
        guard let messages else {
            return .failure("Peep closed the pane")
        }
        for message in messages {
            if let quit = carryOut(viewer.receive(message)) {
                return quit
            }
        }
        return nil
    }

    /// Writes and sends what `output` asks; how to quit, when it quits.
    private func carryOut(_ output: PaneViewer.Output) -> PaneViewer.Quit? {
        terminal.write(output.terminal)
        for message in output.messages {
            do {
                try connection.send(message)
            } catch is PaneConnection.Closed {
                return .failure("lost the connection to Peep (did it quit?)")
            } catch {
                return .failure("couldn't tell Peep about the pane: \(error)")
            }
        }
        return output.quit
    }

    /// Restores the terminal.
    private func finish(_ quit: PaneViewer.Quit) -> PaneViewer.Quit {
        terminal.write(TerminalModes.exit)
        terminal.restore()
        return quit
    }

    private func now() -> Double {
        ProcessInfo.processInfo.systemUptime
    }

    /// `SIGWINCH`, `SIGINT`, `SIGTERM`, and `SIGHUP` go to the pipe instead of their default
    /// actions while the viewer runs.
    private func installSignals() {
        let write = signalPipe.write
        for number in [SIGWINCH, SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                var value = number
                _ = Darwin.write(write, &value, MemoryLayout<Int32>.size)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func removeSignals() {
        for source in signalSources {
            source.cancel()
        }
        for number in [SIGWINCH, SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_DFL)
        }
    }
}
