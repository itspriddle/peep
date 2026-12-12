import AppKit
import Foundation
import PeepCore
import Testing
import WebKit

@testable import PeepApp

/// Rex panes (M8): the overlay panel, and the keys and pointer the pane takes (scroll, copy,
/// links, hover).
@MainActor
@Suite("Rex pane overlay", .serialized, .timeLimit(.minutes(2)))
struct PaneOverlayTests {
    typealias Recorder = PaneTests.Recorder

    /// A shown pane over `file`, its page placed on screen, scroll keys instant.
    static func openShown(
        _ file: URL, recorder: Recorder, placing: PaneTests.FakePanePlacing = .init()
    ) async throws -> PaneSession {
        let session = PaneTests.makeSession(recorder, placing: placing)
        session.scrollsSmoothly = false
        PaneTests.open(file, in: session)
        placing.place(
            RexPaneID(block: PaneTests.block, session: PaneTests.session),
            PanePlacement(frame: NSRect(x: 80, y: 80, width: 420, height: 360), rexWindowNumber: 0, cornerRadius: 8))
        try await PaneTests.waitUntil { !recorder.states.isEmpty }
        return session
    }

    static func evaluate(_ script: String, in session: PaneSession) async throws -> Any? {
        let webView = try #require(session.renderer?.coordinator.webView)
        return try await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: AppScripts.world)
    }

    static func scrollY(_ session: PaneSession) async throws -> Double {
        try #require(try await evaluate("return window.scrollY;", in: session) as? NSNumber).doubleValue
    }

    static func maximumScrollY(_ session: PaneSession) async throws -> Double {
        let result = try await evaluate(
            "return Math.max(0, document.documentElement.scrollHeight - window.innerHeight);", in: session)
        return try #require(result as? NSNumber).doubleValue
    }

    static func command(_ command: PaneCommand, in session: PaneSession) async {
        session.handle(.command(command))
        await session.pendingSteps?.value
    }

    @Test("the overlay is a non-activating panel that never becomes key, kept out of window lists")
    func panel() async throws {
        let files = try PaneTests.makeFiles()
        let recorder = Recorder()
        let session = try await Self.openShown(files.main, recorder: recorder)
        defer { session.end() }
        let panel = try #require(session.renderer?.window)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.styleMask.contains(.borderless))
        #expect(!panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        panel.makeKey()
        #expect(!panel.isKeyWindow)
        #expect(!panel.hidesOnDeactivate)
        #expect(!panel.hasShadow)
        #expect(panel.isExcludedFromWindowsMenu)
        #expect(!panel.isRestorable)
        #expect(panel.tabbingMode == .disallowed)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.ignoresCycle))
        #expect(panel.cornerRadius == 8)
        #expect(panel.frame == NSRect(x: 80, y: 80, width: 420, height: 360))
        #expect(panel.isVisible)
        #expect(!NSApp.windows.contains { $0 === panel && $0.isKeyWindow })

        let webView = try #require(session.renderer?.coordinator.webView)
        #expect(webView.window === panel)
        #expect(webView.acceptsFirstMouse(for: nil), "clicks work without an activating click")
        #expect(webView.trackingAreas.contains { $0.options.contains(.activeAlways) }, "hover while inactive")

        session.end()
        #expect(!panel.isVisible, "ending closes the panel")
    }

    @Test("document windows keep WebKit's first mouse and tracking")
    func windowWebViewUnchanged() {
        let coordinator = WebViewCoordinator()
        #expect(!coordinator.webView.acceptsEveryFirstMouse)
        #expect(!coordinator.webView.trackingAreas.contains { $0.options.contains(.activeAlways) })
        #expect(coordinator.linkFollower == nil)
    }

    @Test("scroll keys move the page; top and bottom reach the ends")
    func scrolling() async throws {
        let files = try PaneTests.makeFiles()
        let recorder = Recorder()
        let session = try await Self.openShown(files.main, recorder: recorder)
        defer { session.end() }
        let maximum = try await Self.maximumScrollY(session)
        #expect(maximum > 400, "the document is longer than the pane")
        #expect(try await Self.scrollY(session) == 0)

        await Self.command(.scroll(.lineDown), in: session)
        let afterLine = try await Self.scrollY(session)
        #expect(afterLine > 0)
        await Self.command(.scroll(.halfPageDown), in: session)
        let afterHalf = try await Self.scrollY(session)
        #expect(afterHalf > afterLine)
        await Self.command(.scroll(.pageDown), in: session)
        let afterPage = try await Self.scrollY(session)
        #expect(afterPage - afterHalf > afterHalf - afterLine, "a page is more than half a page")
        await Self.command(.scroll(.pageUp), in: session)
        #expect(try await Self.scrollY(session) < afterPage)
        await Self.command(.scroll(.halfPageUp), in: session)
        await Self.command(.scroll(.lineUp), in: session)
        #expect(try await Self.scrollY(session) < afterHalf)

        await Self.command(.scroll(.bottom), in: session)
        #expect(abs(try await Self.scrollY(session) - maximum) < 1)
        await Self.command(.scroll(.lineDown), in: session)
        #expect(abs(try await Self.scrollY(session) - maximum) < 1, "stays at the bottom")
        await Self.command(.scroll(.top), in: session)
        #expect(try await Self.scrollY(session) == 0)
        await Self.command(.scroll(.lineUp), in: session)
        #expect(try await Self.scrollY(session) == 0)
    }

    @Test("clicking a link to another file opens it in the pane, with back")
    func linkClick() async throws {
        let files = try PaneTests.makeFiles()
        let recorder = Recorder()
        let session = try await Self.openShown(files.main, recorder: recorder)
        defer { session.end() }
        let clicked = try await Self.evaluate(
            """
            const link = document.querySelector("a[href='other.md']");
            if (link === null) { return false; }
            link.click();
            return true;
            """, in: session)
        #expect(clicked as? Bool == true)
        try await PaneTests.waitUntil { recorder.states.last?.title == "Other" }
        #expect(session.file?.resolvingSymlinksInPath() == files.other.resolvingSymlinksInPath())
        #expect(NSDocumentController.shared.document(for: files.other) == nil, "no window opened")

        session.handle(.command(.back))
        try await PaneTests.waitUntil { recorder.states.last?.title == "Main" }
        #expect(session.file == files.main)
    }

    @Test("an external link opens outside Peep, in the background for a Command-click")
    func externalLink() async throws {
        let files = try PaneTests.makeFiles()
        let recorder = Recorder()
        let session = try await Self.openShown(files.main, recorder: recorder)
        defer { session.end() }
        var opened: [PaneOutsideLink] = []
        session.opensOutside = { opened.append($0) }
        let coordinator = try #require(session.renderer?.coordinator)
        let url = try #require(URL(string: "https://example.com/x"))
        coordinator.followLink(url, opening: .normal)
        coordinator.followLink(url, opening: .newTab)
        #expect(opened == [.open(url, activates: true), .open(url, activates: false)])
        #expect(session.file == files.main)
        #expect(session.history.count == 1)
    }

    @Test("hovering a link sends where it goes as a file or web URL, never peep-doc; leaving clears it")
    func hover() async throws {
        let files = try PaneTests.makeFiles()
        try Data("# Main\n\n[Other](other.md) and [Site](https://example.com/x)\n".utf8).write(to: files.main)
        let recorder = Recorder()
        let session = try await Self.openShown(files.main, recorder: recorder)
        defer { session.end() }

        func hover(_ selector: String) async throws {
            _ = try await Self.evaluate(
                """
                document.querySelector("\(selector)").dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
                return true;
                """, in: session)
        }
        try await hover("a[href='other.md']")
        try await PaneTests.waitUntil { recorder.statuses.last??.hasPrefix("file://") == true }
        let fileStatus = try #require(recorder.statuses.compactMap { $0 }.last)
        #expect(fileStatus.hasSuffix("/other.md"))
        #expect(!fileStatus.contains(DocumentURLScheme.name))

        try await hover("a[href='https://example.com/x']")
        try await PaneTests.waitUntil { recorder.statuses.last == "https://example.com/x" }

        _ = try await Self.evaluate(
            """
            document.body.dispatchEvent(new MouseEvent("mouseout", { bubbles: true, relatedTarget: null }));
            return true;
            """, in: session)
        try await PaneTests.waitUntil { recorder.statuses.last == .some(nil) }
        #expect(!recorder.statuses.contains { $0?.contains(DocumentURLScheme.name) == true })
    }

    @Test("copy puts the selection on the pasteboard as text and HTML; nothing selected says so")
    func copy() async throws {
        let files = try PaneTests.makeFiles()
        let recorder = Recorder()
        let session = try await Self.openShown(files.main, recorder: recorder)
        defer { session.end() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("peep-pane-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        session.pasteboard = pasteboard

        await Self.command(.copy, in: session)
        #expect(recorder.statuses.last == "Nothing selected")
        #expect(pasteboard.string(forType: .string) == nil)

        _ = try await Self.evaluate(
            """
            const heading = document.querySelector("h1");
            const range = document.createRange();
            range.selectNodeContents(heading);
            document.getSelection().removeAllRanges();
            document.getSelection().addRange(range);
            return true;
            """, in: session)
        await Self.command(.copy, in: session)
        #expect(recorder.statuses.last == "Copied")
        #expect(pasteboard.string(forType: .string) == "Main")
        #expect(pasteboard.string(forType: .html)?.contains("Main") == true)
    }

    @Test("find highlights matches in the shown panel and reports them")
    func find() async throws {
        let files = try PaneTests.makeFiles()
        let recorder = Recorder()
        let session = try await Self.openShown(files.main, recorder: recorder)
        defer { session.end() }
        session.handle(.command(.find("Paragraph 11")))
        try await PaneTests.waitUntil { recorder.statuses.contains("1 of 11") }
        #expect(try await Self.scrollY(session) > 0, "scrolled to the first match")
        let highlighted = try await Self.evaluate(
            "return CSS.highlights.size > 0;", in: session)
        #expect(highlighted as? Bool == true)
        session.handle(.command(.findNext))
        try await PaneTests.waitUntil { recorder.statuses.last == "2 of 11" }
    }

    @Test("the panel paints the theme background before the page")
    func background() async throws {
        let renderer = PaneRenderer(theme: .github, isDark: true)
        defer { renderer.close() }
        #expect(renderer.window.container.fillColor == .themeBackground(PaneRenderer.paneTheme(.github).background))
        await renderer.show(Theme.terminal(PaneTests.palette), isDark: true)
        #expect(
            renderer.window.container.fillColor
                == .themeBackground(PaneRenderer.paneTheme(Theme.terminal(PaneTests.palette)).background))
    }
}
