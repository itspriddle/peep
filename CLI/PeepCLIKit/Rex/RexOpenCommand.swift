import ArgumentParser
import CoreFoundation
import Darwin
import Foundation
import PeepCore

/// `peep rex open [--new|--replace] FILE`: the file in a Peep pane beside the caller (#134).
/// Peep.app runs it (the embedded helper) for Markdown clicked in Rex.
struct RexOpenCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "open",
        abstract: "Show a Markdown file in a Rex pane beside this one.",
        discussion: """
            The caller is the Rex pane this runs in (REX_BLOCK), else the focused pane of the \
            focused Rex session. A pane in the caller's window that already shows the file is \
            focused; otherwise the caller is split, the new pane on the right, without taking \
            focus. Without a caller the pane opens in a new Rex window. Prints the pane's Rex \
            block id.
            """
    )

    @Flag(help: "Always open a new pane, even when one already shows the file.")
    var new = false

    @Flag(help: "Show the file in place of the newest pane opened from this one.")
    var replace = false

    @Argument(help: ArgumentHelp("The Markdown file.", valueName: "FILE"), completion: .file())
    var file: String

    func validate() throws {
        if new && replace {
            throw ValidationError("--new and --replace can't be used together")
        }
    }

    var mode: RexOpenTarget.Mode {
        new ? .new : replace ? .replace : .reuse
    }

    func run() async throws {
        let block: String
        do {
            block = try await openFile()
        } catch {
            FileHandle.standardError.write(Data("peep: \(error.message)\n".utf8))
            throw ExitCode(error.status)
        }
        print(block)
    }

    private func openFile() async throws(CLIError) -> String {
        let path = try RexViewCommand.checkedFile(file)
        guard let context = RexOpenContext.live() else {
            throw CLIError(
                "can't find rex (REX_BIN_DIR isn't set and no rex is on PATH)", status: ExitStatus.unavailable)
        }
        return try await Self.open(path, mode: mode, context: context)
    }

    /// Shows `file` (absolute) and returns the pane's block id.
    static func open(_ file: String, mode: RexOpenTarget.Mode, context: RexOpenContext) async throws(CLIError)
        -> String
    {
        let rex = context.rex
        let (caller, view) = Self.caller(context)
        let panes = caller == nil ? [] : try await context.listPanes()
        switch RexOpenTarget.action(file: file, mode: mode, caller: caller, view: view, panes: panes) {
        case .focus(let pane):
            guard rex.run(RexOpenTarget.focusArguments(pane)) != nil else {
                throw CLIError("rex couldn't focus \(pane.block)", status: ExitStatus.unavailable)
            }
            return pane.block
        case .split(let caller):
            return try created(
                rex.run(
                    RexOpenTarget.splitArguments(
                        anchor: caller, opener: caller.block, helper: context.helper, file: file)), "split")
        case .replace(let pane, let caller):
            let block = try created(
                rex.run(
                    RexOpenTarget.splitArguments(
                        anchor: pane, opener: caller.block, helper: context.helper, file: file)), "split")
            // The new pane takes the old one's place once it closes.
            _ = rex.run(RexOpenTarget.closeArguments(pane))
            return block
        case .newWindow:
            return try created(
                rex.run(RexOpenTarget.newWindowArguments(helper: context.helper, file: file)), "run")
        }
    }

    /// The block `rex split --json` or `rex run --json` made.
    private static func created(_ output: Data?, _ command: String) throws(CLIError) -> String {
        guard let block = RexOutput.decode(RexCreatedBlocks.self, output)?.blockIDs.first else {
            throw CLIError("rex \(command) didn't make a pane", status: ExitStatus.unavailable)
        }
        return block
    }

    /// The caller and its session's layout: `REX_BLOCK` (and its session: `REX_SESSION`, else
    /// `rex whoami`), else the focused block of the active window of the focused session (the
    /// session `rex whoami` names, else the one Rex last focused, else the only one). Nil when
    /// there is none.
    static func caller(_ context: RexOpenContext) -> (RexPaneID?, RexSessionView?) {
        let rex = context.rex
        if let pane = RexViewCommand.rexPane(
            environment: context.environment,
            sessionOfBlock: { block, _ in
                let whoAmI = rex.whoAmI()
                return whoAmI?.blockID == block ? whoAmI?.sessionID : nil
            })
        {
            return (pane, rex.sessionView(pane.session))
        }
        let session =
            rex.whoAmI()?.sessionID ?? context.focusedSession()
            ?? rex.sessionIDs().flatMap { $0.count == 1 ? $0.first : nil }
        guard let session, let view = rex.sessionView(session), let block = view.focusedBlockID else {
            return (nil, nil)
        }
        return (RexPaneID(block: block, session: session), view)
    }
}

/// What `peep rex open` works with, so tests can answer with fixtures.
struct RexOpenContext: Sendable {
    var rex: any RexRunning
    var environment: [String: String]
    /// The absolute path of this `peep`, which the new pane runs.
    var helper: String
    /// The session Rex last focused (its `Workspace.lastFocusedSession` preference).
    var focusedSession: @Sendable () -> String?
    /// The panes the app shows (`listPanes`), launching the app when it isn't running.
    var listPanes: @Sendable () async throws(CLIError) -> [PaneSummary]

    /// The real `rex`, this executable, Rex's preferences, and the app; nil without `rex`.
    static func live(environment: [String: String] = ProcessInfo.processInfo.environment) -> RexOpenContext? {
        guard let rex = RexCLI(environment: environment),
            let helper = Bundle.main.executableURL?.resolvingSymlinksInPath().path(percentEncoded: false)
        else {
            return nil
        }
        return RexOpenContext(
            rex: rex, environment: environment, helper: helper, focusedSession: readFocusedSession,
            listPanes: { () async throws(CLIError) -> [PaneSummary] in
                PaneLister.list(try await RexViewCommand.connect())
            })
    }

    @Sendable static func readFocusedSession() -> String? {
        let domain = RexChromeInsets.preferencesDomain as CFString
        CFPreferencesAppSynchronize(domain)
        guard let data = CFPreferencesCopyAppValue("Workspace.lastFocusedSession" as CFString, domain) as? Data else {
            return nil
        }
        return RexWindowPairing.focusedSession(fromPreference: data)
    }
}

/// Asks the app for its panes on a connection of its own (`listPanes`).
enum PaneLister {
    /// How long the app has to answer.
    static let timeout: Int32 = 3000

    /// The app's panes; none when it doesn't answer in time or doesn't know `listPanes` (an
    /// older app closes the connection).
    static func list(_ connection: PaneConnection) -> [PaneSummary] {
        guard (try? connection.send(.listPanes)) != nil else {
            return []
        }
        let deadline = ContinuousClock.now + .milliseconds(Int(timeout))
        while ContinuousClock.now < deadline {
            var poller = pollfd(fd: connection.descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, timeout)
            if ready < 0, errno == EINTR {
                continue
            }
            guard ready > 0, let messages = try? connection.receive() else {
                return []
            }
            for case .panes(let panes) in messages {
                return panes
            }
        }
        return []
    }
}
