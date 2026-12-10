import Foundation
import Testing

@testable import PeepCore

@Suite("Pane conversation")
struct PaneConversationTests {
    let home = URL(filePath: "/Users/someone", directoryHint: .isDirectory)

    @Test("the socket lives in Application Support/Peep/Panes, named by the app's path")
    func socket() {
        let release = PaneConversation.socketURL(home: home, app: URL(filePath: "/Applications/Peep.app"))
        let debug = PaneConversation.socketURL(home: home, app: URL(filePath: "/tmp/build/Debug/Peep.app"))
        #expect(
            release.deletingLastPathComponent().path(percentEncoded: false)
                == "/Users/someone/Library/Application Support/Peep/Panes/")
        #expect(release.lastPathComponent.wholeMatch(of: /[0-9a-f]{16}\.sock/) != nil)
        #expect(release != debug)
        #expect(release == PaneConversation.socketURL(home: home, app: URL(filePath: "/Applications/Peep.app/")))
        #expect(
            release == PaneConversation.socketURL(home: home, app: URL(filePath: "/Applications/./Peep.app")))
        #expect(release.path(percentEncoded: false).utf8.count <= PaneConversation.maximumSocketPath)
    }

    @Test("tiles fit the protocol's limits")
    func tiles() {
        #expect(PaneConversation.tileHeight <= PaneLimits.maximumPanePixels)
    }
}
