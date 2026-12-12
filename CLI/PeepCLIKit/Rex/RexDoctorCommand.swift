import ArgumentParser
import Foundation
import PeepCore

/// `peep rex doctor`: checks what Rex panes need (M8), one line per check.
struct RexDoctorCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "Check what Peep's Rex panes need.",
        discussion: """
            Prints one line per check: ok, warn, or FAIL, with how to fix each FAIL. Exits 1 if \
            any check fails. Run it in a Rex pane.
            """
    )

    func run() throws {
        let checks = RexDoctor.checks(in: .live)
        RexDoctor.report(checks, to: RexToolEnvironment.live.print)
        if checks.contains(where: { $0.result == .failure }) {
            throw ExitCode(1)
        }
    }
}

/// One of `peep rex doctor`'s checks.
struct RexDoctorCheck: Equatable, Sendable {
    enum Result: String, Sendable {
        case passed = "ok"
        case warning = "warn"
        case failure = "FAIL"
    }

    var result: Result
    var summary: String
    /// How to fix it (warnings and failures).
    var fix: String?

    static func passed(_ summary: String) -> RexDoctorCheck {
        RexDoctorCheck(result: .passed, summary: summary)
    }

    static func warning(_ summary: String, fix: String) -> RexDoctorCheck {
        RexDoctorCheck(result: .warning, summary: summary, fix: fix)
    }

    static func failure(_ summary: String, fix: String) -> RexDoctorCheck {
        RexDoctorCheck(result: .failure, summary: summary, fix: fix)
    }
}

/// What `peep rex doctor` checks, over a `RexToolEnvironment`.
enum RexDoctor {
    /// Every check, in order: the pane, `rex` and the server, Peep.app, the default Markdown app,
    /// the setting, the app's socket, and the Rex app on this Mac.
    static func checks(in environment: RexToolEnvironment) -> [RexDoctorCheck] {
        var checks = [pane(environment)]
        checks += rex(environment)
        var app: URL?
        do {
            let located = try environment.locateApp()
            app = located
            var path = located.standardizedFileURL.path(percentEncoded: false)
            if path.count > 1, path.hasSuffix("/") {
                path.removeLast()
            }
            checks.append(.passed("Peep.app at \(path)"))
        } catch {
            checks.append(
                .failure(
                    "can’t find Peep.app",
                    fix: "install Peep in /Applications, or run the peep inside Peep.app (Install Command Line Tool…)"))
        }
        checks.append(defaultApp(environment))
        checks.append(setting(environment))
        if let app {
            checks.append(socket(environment, app: app))
        }
        checks.append(
            environment.isRexAppRunning()
                ? .passed("Rex is running on this Mac")
                : .failure(
                    "Rex isn’t running on this Mac",
                    fix: "open Rex on this Mac: panes show only in a Rex window on the Mac that runs Peep"))
        return checks
    }

    /// The checks as lines: the result, then the summary; a fix on its own indented line.
    static func report(_ checks: [RexDoctorCheck], to print: (String) -> Void) {
        for check in checks {
            print(check.result.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0) + check.summary)
            if let fix = check.fix {
                print("      fix: " + fix)
            }
        }
    }

    private static func pane(_ environment: RexToolEnvironment) -> RexDoctorCheck {
        let variables = environment.variables
        if let block = variables["REX_BLOCK"], block.hasPrefix("block:") {
            return .passed("running in a Rex pane (\(block))")
        }
        if variables["TERM_PROGRAM"] == "rex" {
            return .passed("running in Rex")
        }
        return .warning(
            "not running in a Rex pane", fix: "run peep rex doctor in a Rex pane, where peep rex view runs")
    }

    /// `rex` found, its version, and whether the server answers (`whoami`).
    private static func rex(_ environment: RexToolEnvironment) -> [RexDoctorCheck] {
        guard let rex = environment.rexExecutable() else {
            return [
                .failure(
                    "rex not found (REX_BIN_DIR, then PATH)",
                    fix: "install Rex, and run this in a Rex pane (Rex sets REX_BIN_DIR there)")
            ]
        }
        let path = rex.path(percentEncoded: false)
        let version = environment.runRex(rex, ["version"]).flatMap(versionLine)
        let found = RexDoctorCheck.passed("\(version ?? "rex") at \(path)")
        guard let run = environment.runRex(rex, ["--timeout", "3s", "whoami", "--json"]), run.status == 0,
            let whoami = try? JSONSerialization.jsonObject(with: run.output) as? [String: Any]
        else {
            return [
                found,
                .failure(
                    "the Rex server doesn’t answer (rex whoami)", fix: "open Rex, or check rex whoami in a Rex pane"),
            ]
        }
        if let endpoint = whoami["endpoint"] as? String, !endpoint.hasPrefix("unix:") {
            return [
                found,
                .failure(
                    "the Rex server is remote (\(TerminalText.printable(endpoint)))",
                    fix: "use Rex's server on this Mac: Peep panes need Rex and Peep on the same Mac"),
            ]
        }
        let serverVersion = (whoami["rex_version"] as? String).map { " \(TerminalText.printable($0))" } ?? ""
        return [found, .passed("the Rex server\(serverVersion) answers")]
    }

    /// The first line of `rex version` (`rex 1.0.1`), when it's short and printable.
    static func versionLine(_ run: RexToolEnvironment.RexRun) -> String? {
        guard run.status == 0, let text = String(bytes: run.output.prefix(512), encoding: .utf8),
            let line = text.split(separator: "\n").first.map({ $0.trimmingCharacters(in: .whitespaces) }),
            !line.isEmpty, line.count <= 80
        else {
            return nil
        }
        return TerminalText.printable(line)
    }

    private static func defaultApp(_ environment: RexToolEnvironment) -> RexDoctorCheck {
        let app = environment.defaultMarkdownApp()
        if app?.bundleIdentifier == PeepCommand.appBundleIdentifier {
            return .passed("Peep is the default app for Markdown files")
        }
        let current = app.map { " (it’s \($0.name))" } ?? ""
        return .failure(
            "Peep isn’t the default app for Markdown files\(current)",
            fix:
                "Peep > Settings > General > Make Peep the Default Markdown Viewer (Rex’s clicks go to the default app)"
        )
    }

    private static func setting(_ environment: RexToolEnvironment) -> RexDoctorCheck {
        environment.readClickSetting() == true
            ? .passed("“\(RexClickRouting.settingName)” is on")
            : .failure(
                "“\(RexClickRouting.settingName)” is off",
                fix: "run peep rex setup, or turn it on in Settings > Reading")
    }

    private static func socket(_ environment: RexToolEnvironment, app: URL) -> RexDoctorCheck {
        let url = PaneConversation.socketURL(home: environment.home, app: app)
        switch environment.socketState(url) {
        case .listening:
            return .passed("Peep.app is listening for panes")
        case .notRunning:
            return .passed("Peep.app isn’t running (peep rex view starts it)")
        case .unreachable(let reason):
            return .failure(
                "Peep.app’s pane socket doesn’t answer: \(TerminalText.printable(reason))",
                fix: "quit Peep and run peep rex view again")
        }
    }
}
