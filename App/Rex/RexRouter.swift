import AppKit
import PeepCore

/// Opens a file in a Rex pane instead of a window (#134). `RexRouter` is the real one; tests and
/// UI tests use stand-ins.
@MainActor
protocol RexRouting: AnyObject {
    /// Shows `url` in a Rex pane; whether that worked (else the caller opens a window).
    func route(_ url: URL) async -> Bool
}

/// Runs the app's embedded `peep rex open FILE` (`Contents/Helpers/peep`) for a file clicked in
/// Rex: it finds the clicked pane (the focused block of the session Rex last focused), reuses a
/// pane already showing the file or splits one beside it, and the new pane's `peep rex view`
/// connects back to this app. The helper gets `REX_BIN_DIR` and a `PATH` with Rex's folder and
/// the reader's login shell folders, so it finds `rex` (a GUI app's own `PATH` has only the
/// system's). Only the file's path, which an Open Documents event named, reaches its arguments.
@MainActor
final class RexRouter: RexRouting {
    /// Rex's app and its helpers: a sender whose bundle id starts with this is Rex.
    static let senderBundlePrefix = "com.superlogical.rex"
    /// How long the helper may take before the file opens in a window instead.
    static let timeout: Duration = .seconds(20)

    private let helper: URL
    private let rex: RexCLI
    private var loginPath: [String]?
    private var hasReadLoginPath = false

    init(helper: URL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/peep"), rex: RexCLI = RexCLI()) {
        self.helper = helper
        self.rex = rex
    }

    func route(_ url: URL) async -> Bool {
        let path = url.path(percentEncoded: false)
        guard url.isFileURL, path.hasPrefix("/"),
            FileManager.default.isExecutableFile(atPath: helper.path(percentEncoded: false))
        else {
            return false
        }
        if !hasReadLoginPath {
            loginPath = await LoginShellPath.folders()
            hasReadLoginPath = true
        }
        let environment = Self.environment(
            base: ProcessInfo.processInfo.environment, rex: await rex.executableURL(), loginPath: loginPath)
        let helper = helper
        let seconds = Double(Self.timeout.components.seconds)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(
                    returning: Self.run(helper, ["rex", "open", path], environment: environment, seconds: seconds))
            }
        }
    }

    /// The helper's environment: this app's, without a Rex pane's location (the helper must ask
    /// Rex which pane was clicked), with `REX_BIN_DIR` set to `rex`'s folder and a `PATH` of that
    /// folder, the login shell's folders, then this app's.
    nonisolated static func environment(base: [String: String], rex: URL?, loginPath: [String]?) -> [String: String] {
        var environment = base
        for name in ["REX_BLOCK", "REX_SESSION", "REX_WINDOW"] {
            environment[name] = nil
        }
        var rexFolder = rex?.deletingLastPathComponent().path(percentEncoded: false)
        if let folder = rexFolder, folder.count > 1, folder.hasSuffix("/") {
            rexFolder = String(folder.dropLast())
        }
        if let rexFolder {
            environment["REX_BIN_DIR"] = rexFolder
        }
        var folders: [String] = []
        for folder in [rexFolder].compactMap(\.self) + (loginPath ?? [])
            + (base["PATH"] ?? "").split(separator: ":").map(String.init)
        where folder.hasPrefix("/") && !folders.contains(folder) {
            folders.append(folder)
        }
        environment["PATH"] = folders.joined(separator: ":")
        return environment
    }

    /// Runs the helper, stopping it after `seconds`; whether it exited 0.
    nonisolated private static func run(
        _ helper: URL, _ arguments: [String], environment: [String: String], seconds: Double
    ) -> Bool {
        let process = Process()
        process.executableURL = helper
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
        } catch {
            NSLog("peep: couldn't run %@: %@", helper.path(percentEncoded: false), error.localizedDescription)
            return false
        }
        let timer = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timer)
        let message = errors.fileHandleForReading.readDataToEndOfFile().prefix(2048)
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            NSLog(
                "peep: peep rex open failed (%d): %@", process.terminationStatus,
                String(bytes: message, encoding: .utf8) ?? "")
            return false
        }
        return true
    }
}

#if DEBUG
    /// UI tests' router (`-PeepUITestRexSender`): opens nothing, and says it worked.
    @MainActor
    final class UITestRexRouter: RexRouting {
        private(set) var routed: [URL] = []

        func route(_ url: URL) async -> Bool {
            routed.append(url)
            return true
        }
    }
#endif
