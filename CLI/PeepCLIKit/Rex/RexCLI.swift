import Foundation
import PeepCore

/// Runs Rex's command line tool (M8). `RexCLI` is the real one; tests answer with fixtures.
protocol RexRunning: Sendable {
    /// Runs `rex` with `arguments` and returns its standard output, or nil when it couldn't
    /// run, failed, or took too long.
    func run(_ arguments: [String]) -> Data?
}

/// `rex` by absolute path (#134): `REX_BIN_DIR`'s (Rex sets it in every pane, and Peep.app sets
/// it for `peep rex open`), else the first on `PATH`. Every call has a time limit (`--timeout`
/// for each of Rex's requests, and the process is stopped after `limit`).
struct RexCLI: RexRunning {
    let executable: URL
    let environment: [String: String]
    /// The longest a call may take before it's stopped.
    var limit: Duration = .seconds(15)

    init(executable: URL, environment: [String: String]) {
        self.executable = executable
        self.environment = environment
    }

    /// The `rex` that `environment` finds, or nil when there is none.
    init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let executable = Self.locate(environment: environment) else {
            return nil
        }
        self.init(executable: executable, environment: environment)
    }

    /// `REX_BIN_DIR/rex`, else the first executable `rex` in an absolute `PATH` folder.
    static func locate(
        environment: [String: String], isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> URL? {
        let folders =
            [environment["REX_BIN_DIR"]].compactMap(\.self)
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return folders.lazy.filter { $0.hasPrefix("/") }
            .map { URL(filePath: $0, directoryHint: .isDirectory).appending(path: "rex") }
            .first { isExecutable($0.path(percentEncoded: false)) }
    }

    func run(_ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--timeout", "5s"] + arguments
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else {
            return nil
        }
        let timer = DispatchWorkItem { process.terminate() }
        let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0, data.count < 1 << 22 else {
            return nil
        }
        return data
    }
}

// What `peep rex` reads from `rex`'s JSON output. Unknown keys are ignored.

/// `rex whoami --json`: where the command runs, when it runs in a Rex pane.
struct RexWhoAmI: Decodable {
    var sessionID: String?
    var blockID: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case blockID = "block_id"
    }
}

/// `rex ls --json`.
struct RexSessionList: Decodable {
    var sessions: [RexSessionListEntry]
}

struct RexSessionListEntry: Decodable {
    var sessionID: String

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
    }
}

/// `rex split --json` and `rex run --json`: the blocks made.
struct RexCreatedBlocks: Decodable {
    var blockIDs: [String]

    enum CodingKeys: String, CodingKey {
        case blockIDs = "block_ids"
    }
}

enum RexOutput {
    static func decode<Value: Decodable>(_ type: Value.Type, _ data: Data?) -> Value? {
        data.flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

extension RexRunning {
    /// `rex whoami --json`.
    func whoAmI() -> RexWhoAmI? {
        RexOutput.decode(RexWhoAmI.self, run(["whoami", "--json"]))
    }

    /// `session.view` for `session`.
    func sessionView(_ session: String) -> RexSessionView? {
        guard let parameters = try? JSONEncoder().encode(["session_id": session]),
            let json = String(bytes: parameters, encoding: .utf8),
            let data = run(["api", "call", "session.view", json])
        else {
            return nil
        }
        return try? RexSessionView(json: data)
    }

    /// The ids of every session, from `rex ls --json`.
    func sessionIDs() -> [String]? {
        RexOutput.decode(RexSessionList.self, run(["ls", "--json"]))?.sessions.map(\.sessionID)
    }
}
