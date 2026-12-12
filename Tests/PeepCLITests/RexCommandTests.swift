import Foundation
import Testing

@testable import PeepCLIKit

@Suite("peep rex")
struct RexCommandTests {
    @Test("takes `rex` with a subcommand or help; anything else is peep's own")
    func dispatch() {
        #expect(RexCommand.handles(["rex", "view", "README.md"]))
        #expect(RexCommand.handles(["rex", "help"]))
        #expect(RexCommand.handles(["rex", "--help"]))
        #expect(RexCommand.handles(["rex", "-h"]))
        #expect(!RexCommand.handles(["rex"]), "a file named rex")
        #expect(!RexCommand.handles(["rex", "README.md"]), "files named rex and README.md")
        #expect(!RexCommand.handles(["./rex", "view"]))
        #expect(!RexCommand.handles(["README.md", "rex", "view"]))
        #expect(!RexCommand.handles(["--html", "rex"]))
        #expect(!RexCommand.handles([]))
    }

    @Test("the binary dispatches: peep rex view needs a terminal, peep rex alone opens a file named rex")
    func binary() throws {
        let folder = try TempFolder()
        let file = folder.url.appending(path: "rex")
        try "# Rex file\n".write(to: file, atomically: true, encoding: .utf8)
        let html = try #require(try CLIBinary.run(["--html", "rex"], in: folder.url))
        #expect(html.status == 0)
        #expect(html.stdout.contains("Rex file"))
        let view = try #require(try CLIBinary.run(["rex", "view", "rex"], in: folder.url))
        #expect(view.status == ExitStatus.usage)
        #expect(view.stderr.contains("needs a terminal"))
        let missing = try #require(try CLIBinary.run(["rex", "view", "nope.md"], in: folder.url))
        #expect(missing.status == ExitStatus.noInput)
        let help = try #require(try CLIBinary.run(["rex", "--help"]))
        #expect(help.status == 0)
        #expect(help.stdout.contains("view"))
        let viewHelp = try #require(try CLIBinary.run(["rex", "view", "--help"]))
        #expect(viewHelp.status == 0)
        #expect(viewHelp.stdout.contains("status line"))
        #expect(viewHelp.stdout.contains("Keys:"))
        #expect(viewHelp.stdout.contains("--theme"))
    }

    @Test("--theme takes a theme id, trimmed")
    func themeID() throws {
        #expect(try RexViewCommand.themeID(nil) == nil)
        #expect(try RexViewCommand.themeID(" serif ") == "serif")
        for bad in ["", "  ", "a\u{1B}b", String(repeating: "x", count: 257)] {
            #expect(throws: CLIError.self) { try RexViewCommand.themeID(bad) }
        }
    }
}
