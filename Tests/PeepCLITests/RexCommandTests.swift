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
    }

    @Test("kitty commands carry only numbers and the base64 shared memory name")
    func kitty() {
        #expect(
            KittyGraphics.transmit(imageID: 7, width: 2, height: 3, sharedMemoryName: "/peep1-2")
                == "\u{1B}_Ga=t,q=1,f=32,t=s,i=7,s=2,v=3,S=24;L3BlZXAxLTI=\u{1B}\\")
        #expect(
            KittyGraphics.place(imageID: 7, width: 2, sourceTop: 1, sourceHeight: 2, pixelOffset: 0)
                == "\u{1B}_Ga=p,q=1,i=7,p=1,x=0,y=1,w=2,h=2,C=1\u{1B}\\")
        #expect(KittyGraphics.hide(imageID: 7) == "\u{1B}_Ga=d,q=1,d=i,i=7,p=1\u{1B}\\")
        #expect(KittyGraphics.delete(imageID: 7) == "\u{1B}_Ga=d,q=1,d=I,i=7\u{1B}\\")
    }
}
