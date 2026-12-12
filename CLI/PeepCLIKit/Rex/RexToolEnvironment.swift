import AppKit
import Foundation
import PeepCore
import UniformTypeIdentifiers

/// Everything `peep rex setup` and `peep rex doctor` read or change outside their arguments (M8),
/// as closures, so tests run them against fakes and never touch the reader's defaults, Launch
/// Services, or Rex. `live` is the real Mac.
struct RexToolEnvironment: Sendable {
    /// An app that opens a content type by default.
    struct DefaultApp: Equatable, Sendable {
        var bundleIdentifier: String?
        var name: String
    }

    /// A finished `rex` run.
    struct RexRun: Equatable, Sendable {
        var status: Int32
        var output: Data
    }

    /// Whether the app's pane socket answers.
    enum SocketState: Equatable, Sendable {
        /// The app listens there.
        case listening
        /// Nothing listens (the app isn't running): it's started when a pane opens.
        case notRunning
        /// Something's wrong with it (`peep rex view` would fail).
        case unreachable(String)
    }

    /// The process's environment variables.
    var variables: [String: String]
    /// The reader's home folder (the socket's folder is under it).
    var home: URL
    /// Writes a line (with its newline) to standard output.
    var print: @Sendable (String) -> Void
    /// Whether there's an executable at a path.
    var isExecutable: @Sendable (String) -> Bool
    /// Runs `rex` (by absolute path) with arguments; nil when it couldn't start or timed out.
    var runRex: @Sendable (URL, [String]) -> RexRun?
    /// Peep.app (`AppLocator`).
    var locateApp: @Sendable () throws(CLIError) -> URL
    /// The default app for Markdown (`net.daringfireball.markdown`), if any.
    var defaultMarkdownApp: @Sendable () -> DefaultApp?
    /// The app's `RexOpensClicksInPanes` value, nil when unset.
    var readClickSetting: @Sendable () -> Bool?
    /// Sets the app's `RexOpensClicksInPanes`; false when it couldn't be saved.
    var writeClickSetting: @Sendable (Bool) -> Bool
    /// Tries the socket at a path.
    var socketState: @Sendable (URL) -> SocketState
    /// Whether the Rex app is running on this Mac.
    var isRexAppRunning: @Sendable () -> Bool

    /// The real process, Launch Services, the app's defaults, and Rex.
    static var live: RexToolEnvironment {
        RexToolEnvironment(
            variables: ProcessInfo.processInfo.environment,
            home: FileManager.default.homeDirectoryForCurrentUser,
            print: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) },
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
            runRex: RexProcess.run,
            locateApp: { () throws(CLIError) -> URL in try AppLocator.live.locate() },
            defaultMarkdownApp: {
                guard let type = UTType(RexClickRouting.markdownType),
                    let url = NSWorkspace.shared.urlForApplication(toOpen: type)
                else {
                    return nil
                }
                return DefaultApp(
                    bundleIdentifier: Bundle(url: url)?.bundleIdentifier,
                    name: url.deletingPathExtension().lastPathComponent)
            },
            readClickSetting: {
                let domain = PeepCommand.appBundleIdentifier as CFString
                CFPreferencesAppSynchronize(domain)
                return CFPreferencesCopyAppValue(RexClickRouting.settingKey as CFString, domain) as? Bool
            },
            writeClickSetting: { value in
                let domain = PeepCommand.appBundleIdentifier as CFString
                CFPreferencesSetAppValue(
                    RexClickRouting.settingKey as CFString, (value ? kCFBooleanTrue : kCFBooleanFalse), domain)
                return CFPreferencesAppSynchronize(domain)
            },
            socketState: { url in
                do {
                    return try PaneConnection.connect(to: url.path(percentEncoded: false)) == nil
                        ? .notRunning : .listening
                } catch {
                    return .unreachable((error as? CLIError)?.message ?? error.localizedDescription)
                }
            },
            isRexAppRunning: {
                NSWorkspace.shared.runningApplications.contains {
                    $0.activationPolicy == .regular
                        && $0.bundleIdentifier?.hasPrefix(RexClickRouting.rexBundlePrefix) == true
                }
            })
    }

    /// `rex`: `REX_BIN_DIR`'s (Rex sets it in every pane), else the first on `PATH`.
    func rexExecutable() -> URL? {
        RexProcess.locate(environment: variables, isExecutable: isExecutable)
    }
}

/// What Rex click routing needs from outside the app (M8): the app's setting and the type a
/// click opens.
enum RexClickRouting {
    /// Settings > Reading's "Open Markdown clicked in Rex in a Rex pane": a Bool in the app's
    /// defaults (`PeepCommand.appBundleIdentifier`).
    static let settingKey = "RexOpensClicksInPanes"
    /// The Markdown type whose default app gets Rex's clicks.
    static let markdownType = "net.daringfireball.markdown"
    /// Rex's apps' bundle ids start with this.
    static let rexBundlePrefix = "com.superlogical.rex"
    /// The setting's name, as Settings shows it.
    static let settingName = "Open Markdown clicked in Rex in a Rex pane"
}

/// Finding and running `rex` from the CLI (M8).
enum RexProcess {
    /// How long a `rex` run may take.
    static let timeout: TimeInterval = 5

    /// `rex` in `REX_BIN_DIR`, else the first absolute `PATH` folder with one.
    static func locate(environment: [String: String], isExecutable: (String) -> Bool) -> URL? {
        let folders =
            [environment["REX_BIN_DIR"]].compactMap(\.self)
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return folders.lazy.filter { $0.hasPrefix("/") }
            .map { URL(filePath: $0, directoryHint: .isDirectory).appending(path: "rex") }
            .first { isExecutable($0.path(percentEncoded: false)) }
    }

    /// Runs `rex` with `arguments`, its standard error and input closed off, stopped after
    /// `timeout`.
    @Sendable
    static func run(_ executable: URL, _ arguments: [String]) -> RexToolEnvironment.RexRun? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else {
            return nil
        }
        let timer = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit else {
            return nil
        }
        return RexToolEnvironment.RexRun(status: process.terminationStatus, output: data)
    }
}
