import CoreGraphics
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Running `rex` (M8), with shell scripts standing in for it, and reading Rex's windows.
@Suite("Rex command line", .timeLimit(.minutes(1)))
struct RexCLITests {
    /// Writes a `/bin/sh` script standing in for `rex` into a new temporary folder.
    static func script(_ body: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "rex-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "rex")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false))
        return url
    }

    @Test("returns standard output, with the arguments passed as is")
    func runs() async throws {
        let rex = RexCLI(executable: try Self.script(#"for a in "$@"; do printf '%s\n' "$a"; done"#))
        let output = await rex.run(
            ["api", "call", "session.view", #"{"session_id":"session:a"}"#], timeout: .seconds(5))
        #expect(
            output.flatMap { String(bytes: $0, encoding: .utf8) }
                == "api\ncall\nsession.view\n{\"session_id\":\"session:a\"}\n")
    }

    @Test("decodes session.view and block size")
    func decodes() async throws {
        let fixtures = RexLayoutTrackerTests.fixtures.path(percentEncoded: false)
        let rex = RexCLI(
            executable: try Self.script(
                """
                case "$1" in
                  api) cat '\(fixtures)/session-view-split.json' ;;
                  block) cat '\(fixtures)/block-size-displayed.json' ;;
                esac
                """))
        let view = await rex.sessionView("session:a")
        #expect(view?.label == "peep-fixtures")
        let size = await rex.blockSize("block:a", session: "session:a")
        #expect(size?.isDisplayed == true)
    }

    @Test("a failure, a timeout, or no executable is nil")
    func failures() async throws {
        let failing = RexCLI(executable: try Self.script("echo partial; exit 1"))
        #expect(await failing.run(["version"], timeout: .seconds(5)) == nil)
        let slow = RexCLI(executable: try Self.script("exec sleep 30"))
        let start = ContinuousClock.now
        #expect(await slow.run(["version"], timeout: .milliseconds(200)) == nil)
        #expect(ContinuousClock.now - start < .seconds(10))
        let missing = RexCLI(executable: nil)
        #expect(await missing.run(["version"], timeout: .seconds(1)) == nil)
        var lines = 0
        for await _ in missing.events() {
            lines += 1
        }
        #expect(lines == 0)
    }

    @Test("events arrive a line at a time and end with the process")
    func events() async throws {
        let rex = RexCLI(
            executable: try Self.script(
                #"""
                [ "$*" = "events --all --json" ] || exit 2
                printf '{"a":1}\n{"b":'
                sleep 0.1
                printf '2}\n\n{"c":3}\n'
                """#))
        var lines: [String] = []
        for await line in rex.events() {
            lines.append(String(bytes: line, encoding: .utf8) ?? "")
        }
        #expect(lines == [#"{"a":1}"#, #"{"b":2}"#, #"{"c":3}"#])
    }

    @Test("stopping the events stream stops the process")
    func stopsEvents() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "rex-events-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pidFile = folder.appending(path: "pid").path(percentEncoded: false)
        let rex = RexCLI(executable: try Self.script("echo $$ > '\(pidFile)'; echo '{}'; exec sleep 30"))
        for await _ in rex.events() {
            break
        }
        let text = try String(contentsOfFile: pidFile, encoding: .utf8)
        let pid = try #require(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        for _ in 0..<100 where kill(pid, 0) == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(kill(pid, 0) != 0, "the process is gone")
    }

    @Test("Rex's windows: owner Rex, the normal layer, big enough")
    func windowList() {
        func entry(owner: String = "Rex", layer: Int = 0, width: Double = 1200, number: Int = 5) -> [String: Any] {
            [
                kCGWindowNumber as String: number, kCGWindowOwnerName as String: owner, kCGWindowLayer as String: layer,
                kCGWindowName as String: "work",
                kCGWindowBounds as String: CGRect(x: 10, y: 20, width: width, height: 700).dictionaryRepresentation,
            ]
        }
        #expect(
            RexWindowList.window(from: entry())
                == RexWindow(number: 5, title: "work", bounds: CGRect(x: 10, y: 20, width: 1200, height: 700)))
        #expect(RexWindowList.window(from: entry(owner: "Rex Nightly")) != nil)
        #expect(RexWindowList.window(from: entry(owner: "Rexx")) == nil)
        #expect(RexWindowList.window(from: entry(layer: 3)) == nil)
        #expect(RexWindowList.window(from: entry(width: 150)) == nil)
    }
}
