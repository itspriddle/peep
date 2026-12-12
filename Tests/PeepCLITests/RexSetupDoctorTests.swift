import Foundation
import Testing

@testable import PeepCLIKit
@testable import PeepCore

/// `peep rex setup` and `peep rex doctor` (M8) against a fake Mac: no real defaults, Launch
/// Services, sockets, or Rex.
@Suite("peep rex setup and doctor")
struct RexSetupDoctorTests {
    static let rexFolder = "/fake/Rex Server.app/Contents/MacOS"
    static let rex = URL(filePath: rexFolder + "/rex")
    static let app = URL(filePath: "/Applications/Peep.app", directoryHint: .isDirectory)
    static let whoami = Data(
        #"{"endpoint":"unix:///tmp/rex.sock","rex_version":"1.0.1","session_id":"session:01","block_id":"block:01"}"#
            .utf8)

    /// A fake Mac that records what's printed, written, and asked.
    final class FakeMac: @unchecked Sendable {
        private let lock = NSLock()
        var variables = [
            "TERM_PROGRAM": "rex", "REX_BLOCK": "block:01a2", "REX_BIN_DIR": rexFolder, "PATH": "/usr/bin",
        ]
        var executables: Set<String> = [rex.path(percentEncoded: false)]
        var version: RexToolEnvironment.RexRun? = .init(status: 0, output: Data("rex 1.0.1\ncommit: abc\n".utf8))
        var whoamiRun: RexToolEnvironment.RexRun? = .init(status: 0, output: whoami)
        var app: URL? = RexSetupDoctorTests.app
        var defaultApp: RexToolEnvironment.DefaultApp? = .init(bundleIdentifier: "now.peep.Peep", name: "Peep")
        var setting: Bool?
        var savesSetting = true
        var socket = RexToolEnvironment.SocketState.notRunning
        var rexRunning = true

        private(set) var lines: [String] = []
        private(set) var writes: [Bool] = []
        private(set) var rexRuns: [[String]] = []
        private(set) var socketsTried: [URL] = []

        var output: String { lock.withLock { lines.joined(separator: "\n") } }

        var environment: RexToolEnvironment {
            RexToolEnvironment(
                variables: variables, home: URL(filePath: "/Users/reader", directoryHint: .isDirectory),
                print: { line in self.lock.withLock { self.lines.append(line) } },
                isExecutable: { path in self.lock.withLock { self.executables.contains(path) } },
                runRex: { executable, arguments in
                    self.lock.withLock {
                        self.rexRuns.append([executable.path(percentEncoded: false)] + arguments)
                        return arguments == ["version"] ? self.version : self.whoamiRun
                    }
                },
                locateApp: { () throws(CLIError) -> URL in
                    guard let app = self.lock.withLock({ self.app }) else {
                        throw CLIError("can't find Peep.app", status: ExitStatus.unavailable)
                    }
                    return app
                },
                defaultMarkdownApp: { self.lock.withLock { self.defaultApp } },
                readClickSetting: { self.lock.withLock { self.setting } },
                writeClickSetting: { value in
                    self.lock.withLock {
                        self.writes.append(value)
                        if self.savesSetting {
                            self.setting = value
                        }
                        return self.savesSetting
                    }
                },
                socketState: { url in
                    self.lock.withLock {
                        self.socketsTried.append(url)
                        return self.socket
                    }
                },
                isRexAppRunning: { self.lock.withLock { self.rexRunning } })
        }
    }

    // MARK: setup

    @Test("setup turns the setting on and confirms Peep is the default Markdown app")
    func setup() {
        let mac = FakeMac()
        #expect(RexSetup.run(dryRun: false, in: mac.environment) == 0)
        #expect(mac.writes == [true])
        #expect(mac.setting == true)
        #expect(mac.output.contains("Turned on “Open Markdown clicked in Rex in a Rex pane”"))
        #expect(mac.output.contains("Peep is the default app for Markdown files."))

        #expect(RexSetup.run(dryRun: false, in: mac.environment) == 0)
        #expect(mac.writes == [true], "already on: nothing written")
        #expect(mac.output.contains("Already on:"))
    }

    @Test("setup --dry-run changes nothing and says what it would do")
    func dryRun() {
        let mac = FakeMac()
        mac.defaultApp = .init(bundleIdentifier: "com.apple.TextEdit", name: "TextEdit")
        #expect(RexSetup.run(dryRun: true, in: mac.environment) == 0)
        #expect(mac.writes.isEmpty)
        #expect(mac.output.contains("Would turn on"))
        #expect(mac.output.contains("Peep isn’t the default app for Markdown files (it’s TextEdit)"))
        #expect(mac.output.contains("Settings > General"))
        #expect(mac.output.contains("Nothing was changed (--dry-run)."))
    }

    @Test("setup points to Settings when Peep isn't the default, and fails when it can't save")
    func setupProblems() {
        let mac = FakeMac()
        mac.defaultApp = nil
        mac.savesSetting = false
        #expect(RexSetup.run(dryRun: false, in: mac.environment) == ExitStatus.cannotCreate)
        #expect(mac.output.contains("Couldn’t turn on"))
        #expect(mac.output.contains("Peep isn’t the default app for Markdown files, so"))
    }

    // MARK: doctor

    static func lines(_ checks: [RexDoctorCheck]) -> [String] {
        var lines: [String] = []
        RexDoctor.report(checks, to: { lines.append($0) })
        return lines
    }

    @Test("doctor: every check ok on a set-up Mac, one line each")
    func doctorAllOK() {
        let mac = FakeMac()
        mac.setting = true
        mac.socket = .listening
        let checks = RexDoctor.checks(in: mac.environment)
        #expect(checks.allSatisfy { $0.result == .passed }, "\(checks)")
        let lines = Self.lines(checks)
        #expect(lines.count == 8)
        #expect(lines.allSatisfy { $0.hasPrefix("ok    ") })
        #expect(lines.contains("ok    rex 1.0.1 at \(Self.rex.path(percentEncoded: false))"))
        #expect(lines.contains("ok    the Rex server 1.0.1 answers"))
        #expect(lines.contains("ok    Peep.app at /Applications/Peep.app"))
        #expect(lines.contains("ok    Peep.app is listening for panes"))
        #expect(mac.rexRuns.last == [Self.rex.path(percentEncoded: false), "--timeout", "3s", "whoami", "--json"])
        #expect(mac.socketsTried == [PaneConversation.socketURL(home: mac.environment.home, app: Self.app)])
    }

    @Test("doctor: each failure has a fix; outside Rex is a warning; Peep not running is ok")
    func doctorFailures() {
        let mac = FakeMac()
        mac.variables = ["PATH": "/usr/bin"]
        mac.defaultApp = .init(bundleIdentifier: "com.apple.TextEdit", name: "TextEdit")
        mac.rexRunning = false
        let checks = RexDoctor.checks(in: mac.environment)
        #expect(checks.first?.result == .warning)
        #expect(checks.contains { $0.result == .failure && $0.summary.hasPrefix("rex not found") })
        #expect(checks.contains { $0.result == .failure && $0.summary.contains("TextEdit") })
        #expect(checks.contains { $0.result == .failure && $0.summary.hasSuffix("is off") })
        #expect(checks.contains { $0.result == .failure && $0.summary == "Rex isn’t running on this Mac" })
        #expect(checks.contains { $0.result == .passed && $0.summary.hasPrefix("Peep.app isn’t running") })
        #expect(checks.filter { $0.result != .passed }.allSatisfy { $0.fix?.isEmpty == false })
        let lines = Self.lines(checks)
        #expect(lines.first == "warn  not running in a Rex pane")
        #expect(lines.contains { $0.hasPrefix("FAIL  ") })
        #expect(lines.contains { $0.hasPrefix("      fix: ") })
    }

    @Test("doctor: rex found on PATH; a server that doesn't answer, or a remote one, fails")
    func doctorServer() {
        let mac = FakeMac()
        mac.variables = ["PATH": "relative:/opt/rex/bin"]
        mac.executables = ["/opt/rex/bin/rex"]
        mac.whoamiRun = .init(status: 1, output: Data())
        var checks = RexDoctor.checks(in: mac.environment)
        #expect(checks.contains { $0.summary == "rex 1.0.1 at /opt/rex/bin/rex" })
        #expect(checks.contains { $0.result == .failure && $0.summary.contains("doesn’t answer") })

        mac.whoamiRun = .init(status: 0, output: Data(#"{"endpoint":"tcp://10.0.0.2:7000"}"#.utf8))
        mac.version = nil
        checks = RexDoctor.checks(in: mac.environment)
        #expect(checks.contains { $0.result == .passed && $0.summary == "rex at /opt/rex/bin/rex" })
        #expect(checks.contains { $0.result == .failure && $0.summary.contains("remote") })
    }

    @Test("doctor: no Peep.app fails and skips the socket; a broken socket fails")
    func doctorApp() {
        let mac = FakeMac()
        mac.app = nil
        var checks = RexDoctor.checks(in: mac.environment)
        #expect(checks.contains { $0.result == .failure && $0.summary == "can’t find Peep.app" })
        #expect(mac.socketsTried.isEmpty)
        mac.app = Self.app
        mac.socket = .unreachable("Permission denied")
        checks = RexDoctor.checks(in: mac.environment)
        #expect(checks.contains { $0.result == .failure && $0.summary.hasSuffix("doesn’t answer: Permission denied") })
    }

    @Test("rex version's first line is kept only when short and printable")
    func versionLine() {
        #expect(RexDoctor.versionLine(.init(status: 0, output: Data("rex 1.0.1\nx".utf8))) == "rex 1.0.1")
        #expect(RexDoctor.versionLine(.init(status: 2, output: Data("rex 1.0.1".utf8))) == nil)
        #expect(RexDoctor.versionLine(.init(status: 0, output: Data(String(repeating: "x", count: 100).utf8))) == nil)
        #expect(
            RexDoctor.versionLine(.init(status: 0, output: Data("rex \u{1B}[31m1".utf8)))?.contains("\u{1B}") == false)
    }

    @Test("the binary has setup and doctor, with help")
    func binary() throws {
        #expect(RexCommand.handles(["rex", "setup"]))
        #expect(RexCommand.handles(["rex", "doctor"]))
        let help = try #require(try CLIBinary.run(["rex", "--help"]))
        #expect(help.stdout.contains("setup"))
        #expect(help.stdout.contains("doctor"))
        let setupHelp = try #require(try CLIBinary.run(["rex", "setup", "--help"]))
        #expect(setupHelp.status == 0)
        #expect(setupHelp.stdout.contains("--dry-run"))
    }
}
