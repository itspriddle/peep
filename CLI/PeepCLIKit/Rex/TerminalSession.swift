import Darwin
import Foundation

/// The pane's terminal (#133): raw mode on standard input, and writes to standard output.
/// `restore()` puts the terminal back; the run loop calls it on every way out.
final class TerminalSession {
    let input = STDIN_FILENO
    let output = STDOUT_FILENO
    private var saved = termios()
    private var isRaw = false

    /// Fails unless standard input and output are a terminal.
    init() throws(CLIError) {
        guard isatty(input) == 1, isatty(output) == 1 else {
            throw CLIError(
                "peep rex view needs a terminal (it runs in a Rex pane); use peep FILE for a window",
                status: ExitStatus.usage)
        }
    }

    /// Raw input: no echo, no line editing, no signals from keys (Ctrl-C arrives as a key).
    func enterRawMode() throws(CLIError) {
        guard tcgetattr(input, &saved) == 0 else {
            throw CLIError.posix("terminal", errno, status: ExitStatus.ioError)
        }
        var raw = saved
        cfmakeraw(&raw)
        guard tcsetattr(input, TCSAFLUSH, &raw) == 0 else {
            throw CLIError.posix("terminal", errno, status: ExitStatus.ioError)
        }
        isRaw = true
    }

    func restore() {
        if isRaw {
            tcsetattr(input, TCSAFLUSH, &saved)
            isRaw = false
        }
    }

    /// The pane's cells and pixels (`TIOCGWINSZ`); pixels are 0 when the terminal doesn't say.
    func geometry() -> PaneViewer.Geometry? {
        var size = winsize()
        guard ioctl(output, TIOCGWINSZ, &size) == 0, size.ws_row > 0, size.ws_col > 0 else {
            return nil
        }
        return PaneViewer.Geometry(
            rows: Int(size.ws_row), columns: Int(size.ws_col), pixelWidth: Int(size.ws_xpixel),
            pixelHeight: Int(size.ws_ypixel))
    }

    /// Writes all of `text`. Best effort: a terminal that's gone ends the run loop through its
    /// input.
    func write(_ text: String) {
        guard !text.isEmpty else { return }
        var bytes = Array(text.utf8)[...]
        while !bytes.isEmpty {
            let written = bytes.withUnsafeBytes { Darwin.write(output, $0.baseAddress, $0.count) }
            if written < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                return
            }
            bytes = bytes.dropFirst(written)
        }
    }

    /// Reads what's available (after `poll` said so); nil at end of input or on an error.
    func read() -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            if count > 0 { return Array(buffer.prefix(count)) }
            if count < 0, errno == EINTR { continue }
            return nil
        }
    }
}
