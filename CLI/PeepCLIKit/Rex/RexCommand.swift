import ArgumentParser
import Foundation
import PeepCore

/// `peep rex`: Peep in Rex terminal panes (M8). A command of its own, not a subcommand of
/// `PeepCommand`: `peep`'s FILE argument would take `rex view x.md` as three files, and
/// subcommands would add a `help` subcommand the man page and completions don't expect. So
/// `PeepMain` runs this only when `handles(_:)` says the arguments are for it, and `peep rex`
/// alone, or a file named `rex`, still opens a file.
public struct RexCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "peep rex",
        abstract: "Show Markdown in Rex terminal panes.",
        discussion: "Run in a pane of Rex (https://www.superlogical.com/rex), the terminal multiplexer.",
        subcommands: [RexViewCommand.self]
    )

    public init() {}

    /// Whether `arguments` (without the program name) are `rex` and one of its subcommands or a
    /// help request.
    public static func handles(_ arguments: [String]) -> Bool {
        guard arguments.count >= 2, arguments[0] == "rex" else {
            return false
        }
        let names = configuration.subcommands.compactMap { $0.configuration.commandName }
        return (names + ["help", "-h", "--help"]).contains(arguments[1])
    }
}

/// `peep rex view FILE`: the document in this pane, shown by Peep.app in a window it lays over
/// the pane (M8).
struct RexViewCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "view",
        abstract: "Show a Markdown file in this terminal pane.",
        discussion: """
            Run in a Rex pane. Peep.app (started in the background if it isn't running) lays \
            the rendered page in a window over every row of the pane but the last, which is \
            this command's status line: the title, find, hovered links, and messages. The page \
            takes the mouse (scroll, select, click links) while Rex stays the active app; keys \
            typed in the pane go to the page. Colors follow the terminal's unless --theme picks \
            a Peep theme. The page reloads when the file is saved.

            Keys: j/k or the arrows scroll a line, d/u half a page, Space/b a page, g/G to the \
            top or end. / finds (Enter searches, Esc cancels), n/N go to the next or previous \
            match, Esc ends the find. Backspace or H goes back, L forward. +, -, and 0 zoom. c \
            copies the selection, o opens the file in a Peep window, r reloads the terminal's \
            colors, ? shows the keys, and q quits.
            """
    )

    @Option(
        help: ArgumentHelp("A Peep theme for the page, instead of the terminal's colors.", valueName: "ID"),
        completion: .custom { _, _, _ in ThemeRegistry.bundled.themes.map(\.id) })
    var theme: String?

    /// The Rex block that asked for this pane (`peep rex open`, #134).
    @Option(help: .hidden) var opener: String?

    @Argument(help: ArgumentHelp("The Markdown file.", valueName: "FILE"), completion: .file())
    var file: String

    func run() async throws {
        let status: Int32
        do {
            status = try await view()
        } catch {
            FileHandle.standardError.write(Data("peep: \(error.message)\n".utf8))
            throw ExitCode(error.status)
        }
        if status != 0 {
            throw ExitCode(status)
        }
    }

    /// Runs the pane; the exit status (nonzero after a signal).
    private func view() async throws(CLIError) -> Int32 {
        let url = URL(filePath: file, relativeTo: URL.currentDirectory()).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory),
            !isDirectory.boolValue, FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false))
        else {
            throw CLIError("\(file): no such readable file", status: ExitStatus.noInput)
        }
        let path = url.path(percentEncoded: false)
        guard path.utf8.count <= PaneLimits.maximumPath else {
            throw CLIError("\(file): the path is too long", status: ExitStatus.usage)
        }
        let themeID = try Self.themeID(theme)
        let terminal = try TerminalSession()
        guard let pane = Self.rexPane() else {
            throw CLIError(
                "peep rex view runs in a Rex pane (REX_BLOCK isn't set, or Rex didn't name its session); use peep FILE for a window",
                status: ExitStatus.usage)
        }
        if let opener {
            let check = PaneMessage.state(PaneState(file: "/", title: "", openedAt: 0, opener: opener))
            guard (try? check.validate()) != nil else {
                throw CLIError("--opener takes a Rex block id", status: ExitStatus.usage)
            }
        }
        guard let geometry = terminal.geometry() else {
            throw CLIError("can't read the pane's size", status: ExitStatus.ioError)
        }
        let connection = try await Self.connect()
        let viewer = PaneViewer(file: path, pane: pane, opener: opener, themeID: themeID, geometry: geometry)
        let loop = try PaneRunLoop(terminal: terminal, connection: connection, viewer: viewer)
        try terminal.enterRawMode()
        switch loop.run() {
        case .normal:
            return 0
        case .failure(let message):
            throw CLIError(message, status: ExitStatus.unavailable)
        case .signalled(let number):
            return 128 + number
        }
    }

    /// `--theme`'s id, trimmed; nil without one.
    static func themeID(_ value: String?) throws(CLIError) -> String? {
        guard let value else {
            return nil
        }
        let id = value.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty, id.utf8.count <= 256, !id.unicodeScalars.contains(where: { $0.value < 0x20 }) else {
            throw CLIError("--theme takes a theme id", status: ExitStatus.usage)
        }
        return id
    }

    /// The app's connection. Debug builds only: `PEEP_TEST_PANE_SOCKET` names a socket to use
    /// instead (the end-to-end tests' fake app), and nothing is launched.
    private static func connect() async throws(CLIError) -> PaneConnection {
        #if DEBUG
            if let path = ProcessInfo.processInfo.environment["PEEP_TEST_PANE_SOCKET"] {
                guard let connection = try PaneConnection.connect(to: path) else {
                    throw CLIError("nothing listens at \(path)", status: ExitStatus.unavailable)
                }
                return connection
            }
        #endif
        let app = try AppLocator.live.locate()
        return try await PaneConnection.connect(toAppAt: app, home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// The Rex pane this runs in: `REX_BLOCK`, which Rex sets for every pane's program, and
    /// `REX_SESSION`. Rex sets that one only for interactive shells, so without it the session
    /// comes from `rex whoami` (`sessionOfBlock`), which names the block it answers for.
    static func rexPane(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        sessionOfBlock: (_ block: String, _ environment: [String: String]) -> String? = askRexForSession
    ) -> RexPaneID? {
        guard let block = environment["REX_BLOCK"], block.hasPrefix("block:") else {
            return nil
        }
        if let session = environment["REX_SESSION"], session.hasPrefix("session:") {
            return RexPaneID(block: block, session: session)
        }
        guard let session = sessionOfBlock(block, environment), session.hasPrefix("session:") else {
            return nil
        }
        return RexPaneID(block: block, session: session)
    }

    /// `rex whoami --json`'s session, when it answers for `block`. `rex` is `REX_BIN_DIR`'s
    /// (Rex sets it in every pane), else the first on `PATH`.
    static func askRexForSession(block: String, environment: [String: String]) -> String? {
        let folders =
            [environment["REX_BIN_DIR"]].compactMap(\.self)
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        guard
            let rex = folders.lazy.filter({ $0.hasPrefix("/") }).map({ URL(filePath: $0).appending(path: "rex") })
                .first(where: { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) })
        else {
            return nil
        }
        let process = Process()
        process.executableURL = rex
        process.arguments = ["--timeout", "3s", "whoami", "--json"]
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, data.count < 1 << 20,
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            object["block_id"] as? String == block
        else {
            return nil
        }
        return object["session_id"] as? String
    }
}
