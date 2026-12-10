import AppKit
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

/// `peep rex view FILE`: the document in this pane, drawn by Peep.app (#133).
struct RexViewCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "view",
        abstract: "Show a Markdown file in this terminal pane.",
        discussion: """
            Peep.app renders the page (it starts hidden if it isn't running) and the pane shows it \
            with the kitty graphics protocol. Colors follow the terminal's unless --theme picks a \
            Peep theme. Press ? in the pane for its keys, q to quit.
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
        do {
            try await view()
        } catch let error as CLIError {
            FileHandle.standardError.write(Data("peep: \(error.message)\n".utf8))
            throw ExitCode(error.status)
        }
    }

    private func view() async throws(CLIError) {
        let url = URL(filePath: file, relativeTo: URL.currentDirectory()).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory),
            !isDirectory.boolValue, FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false))
        else {
            throw CLIError("\(file): no such readable file", status: ExitStatus.noInput)
        }
        let terminal = try TerminalSession()
        guard let geometry = terminal.geometry() else {
            throw CLIError("can't read the pane's size", status: ExitStatus.ioError)
        }
        let connection = try await Self.connect()
        let viewer = PaneViewer(
            file: url.path(percentEncoded: false), opener: opener,
            themeID: theme?.trimmingCharacters(in: .whitespaces), geometry: geometry, scale: Self.scale())
        try terminal.enterRawMode()
        let loop = try PaneRunLoop(terminal: terminal, connection: connection, viewer: viewer)
        if let failure = loop.run() {
            throw CLIError(failure, status: ExitStatus.unavailable)
        }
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

    /// Device pixels per CSS pixel: the main screen's (2 on Retina), so the page's type is as
    /// large as in a window. Debug builds: `PEEP_TEST_PANE_SCALE` sets it.
    private static func scale() -> Double {
        #if DEBUG
            if let text = ProcessInfo.processInfo.environment["PEEP_TEST_PANE_SCALE"], let value = Double(text) {
                return min(max(value, PaneLimits.scales.lowerBound), PaneLimits.scales.upperBound)
            }
        #endif
        let value = NSScreen.main?.backingScaleFactor ?? 2
        return min(max(Double(value), PaneLimits.scales.lowerBound), PaneLimits.scales.upperBound)
    }
}
