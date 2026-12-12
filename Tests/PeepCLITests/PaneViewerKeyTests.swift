import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

@Suite("Pane viewer keys")
struct PaneViewerKeyTests: PaneViewerTesting {
    @Test("keys send commands; find is typed in the status line")
    func commands() {
        var (viewer, _) = showing()
        var parser = TerminalInputParser()
        func send(_ text: String) -> PaneViewer.Output {
            viewer.receive(parser.read(Array(text.utf8)), pending: false, now: 2)
        }
        #expect(send("+").messages == [.command(.zoomIn)])
        #expect(send("-").messages == [.command(.zoomOut)])
        #expect(send("0").messages == [.command(.zoomReset)])
        #expect(send("H").messages == [.command(.back)])
        #expect(send("L").messages == [.command(.forward)])
        #expect(send("o").messages == [.command(.popOut)])
        #expect(send("c").messages == [.command(.copy)])
        #expect(send("n").messages.isEmpty, "no find yet")
        let typing = send("/ne")
        #expect(typing.terminal.contains("/ne"))
        #expect(typing.messages.isEmpty)
        #expect(send("\u{7F}x\r").messages == [.command(.find("nx"))])
        #expect(send("n").messages == [.command(.findNext)])
        #expect(send("N").messages == [.command(.findPrevious)])
        #expect(viewer.receive(.status("2 of 5")).terminal.contains("2 of 5"))
        var escape = TerminalInputParser()
        #expect(
            viewer.receive(escape.read([0x1B]) + escape.flush(), pending: false, now: 3).messages == [
                .command(.endFind)
            ])
        #expect(send("q").quit == .normal)
        #expect(send("\u{1B}[99;5u").quit == .normal)
    }

    /// Bytes a terminal sends (legacy, and kitty's `CSI u` with `CSI > 1 u` on) and the command
    /// each asks for.
    static let keyTable: [(String, PaneMessage?)] = [
        ("j", .command(.scroll(.lineDown))),
        ("\u{1B}[B", .command(.scroll(.lineDown))),
        ("\u{1B}OB", .command(.scroll(.lineDown))),
        ("\r", .command(.scroll(.lineDown))),
        ("\u{1B}[13u", .command(.scroll(.lineDown))),
        ("\u{1B}[57414u", .command(.scroll(.lineDown))),
        ("\u{05}", .command(.scroll(.lineDown))),
        ("k", .command(.scroll(.lineUp))),
        ("\u{1B}[A", .command(.scroll(.lineUp))),
        ("\u{1B}[121;5u", .command(.scroll(.lineUp))),
        ("d", .command(.scroll(.halfPageDown))),
        ("\u{04}", .command(.scroll(.halfPageDown))),
        ("u", .command(.scroll(.halfPageUp))),
        ("\u{1B}[117;5u", .command(.scroll(.halfPageUp))),
        (" ", .command(.scroll(.pageDown))),
        ("\u{1B}[6~", .command(.scroll(.pageDown))),
        ("\u{06}", .command(.scroll(.pageDown))),
        ("\u{1B}[102;5u", .command(.scroll(.pageDown))),
        ("\u{1B}[32;2u", .command(.scroll(.pageUp))),
        ("b", .command(.scroll(.pageUp))),
        ("\u{1B}[5~", .command(.scroll(.pageUp))),
        ("\u{02}", .command(.scroll(.pageUp))),
        ("g", .command(.scroll(.top))),
        ("\u{1B}[H", .command(.scroll(.top))),
        ("\u{1B}[1~", .command(.scroll(.top))),
        ("G", .command(.scroll(.bottom))),
        ("\u{1B}[103;2u", .command(.scroll(.bottom))),
        ("\u{1B}[F", .command(.scroll(.bottom))),
        ("\u{1B}[4~", .command(.scroll(.bottom))),
        ("\u{7F}", .command(.back)),
        ("\u{1B}[127u", .command(.back)),
        ("H", .command(.back)),
        ("\u{1B}[104;2u", .command(.back)),
        ("L", .command(.forward)),
        ("+", .command(.zoomIn)),
        ("=", .command(.zoomIn)),
        ("\u{1B}[43;2u", .command(.zoomIn)),
        ("\u{1B}[57413u", .command(.zoomIn)),
        ("-", .command(.zoomOut)),
        ("0", .command(.zoomReset)),
        ("c", .command(.copy)),
        ("y", .command(.copy)),
        ("o", .command(.popOut)),
        ("f", nil),
        ("x", nil),
        ("n", nil),
        ("N", nil),
        ("\u{1B}[27u", nil),
        ("\u{1B}[99;3u", nil),
        ("\u{1B}j", nil),
        ("\u{0F}", nil),
        ("\u{1B}[1;5P", nil),
    ]

    @Test("each key sends its command", arguments: keyTable.indices)
    func keyCommand(_ index: Int) {
        let (bytes, expected) = Self.keyTable[index]
        var (viewer, _) = showing()
        let output = type(&viewer, bytes)
        #expect(output.messages == (expected.map { [$0] } ?? []), "\(bytes.debugDescription)")
        #expect(output.quit == nil)
    }

    @Test("q, Ctrl-C, and kitty's Ctrl-C quit, even before the app has the pane")
    func quitting() {
        for bytes in ["q", "\u{03}", "\u{1B}[99;5u"] {
            var (viewer, _) = showing()
            #expect(type(&viewer, bytes).quit == .normal)
            var opening = self.viewer()
            _ = opening.start(now: 0)
            #expect(type(&opening, bytes).quit == .normal)
        }
        var (viewer, _) = showing()
        #expect(type(&viewer, "\u{1B}[113;5u").quit == nil, "Ctrl-Q isn't q")
    }

    @Test("keys before open sends nothing: the app hears open first")
    func keysWhileQuerying() {
        var viewer = self.viewer()
        _ = viewer.start(now: 0)
        #expect(type(&viewer, "jG/x\r+").messages.isEmpty)
        #expect(viewer.findInput == nil)
    }

    @Test("find: / or Cmd-F types a query in the status line with the cursor after it")
    func findTyping() {
        var (viewer, _) = showing()
        let started = type(&viewer, "/")
        #expect(statusText(started)?.hasPrefix("/ ") == true)
        #expect(started.terminal.hasSuffix("\u{1B}[39;2H\u{1B}[?25h"), "the cursor shows after the slash")
        let typed = type(&viewer, "ne")
        #expect(typed.messages.isEmpty)
        #expect(statusText(typed)?.hasPrefix("/ne ") == true)
        #expect(typed.terminal.hasSuffix("\u{1B}[39;4H\u{1B}[?25h"))
        #expect(type(&viewer, "jq\u{1B}[99;5u").quit == .normal, "Ctrl-C quits while typing")

        (viewer, _) = showing()
        _ = type(&viewer, "\u{1B}[102;9u")
        #expect(viewer.findInput?.isEmpty == true, "Cmd-F")
        _ = type(&viewer, "qGx\u{7F}\u{7F}")
        #expect(viewer.findInput == "q", "q and G are typed, Backspace deletes")
        let sent = type(&viewer, "\r")
        #expect(sent.messages == [.command(.find("q"))])
        #expect(sent.terminal.hasSuffix("\u{1B}[?25l"), "the cursor hides again")
        #expect(viewer.findInput == nil)
        #expect(viewer.findActive)
    }

    @Test("find: Esc or Backspace on an empty query cancels typing; an empty query sends nothing")
    func findCancel() {
        var (viewer, _) = showing()
        let cancelled = type(&viewer, "/abc\u{1B}[27u")
        #expect(cancelled.messages.isEmpty)
        #expect(viewer.findInput == nil)
        #expect(!viewer.findActive)
        #expect(type(&viewer, "/\u{7F}").messages.isEmpty)
        #expect(viewer.findInput == nil)
        #expect(type(&viewer, "/\r").messages.isEmpty)
        #expect(!viewer.findActive)
    }

    @Test("find: n and N step through matches only while a find is active; Esc ends it")
    func findSteps() {
        var (viewer, _) = showing()
        #expect(type(&viewer, "n").messages.isEmpty)
        _ = type(&viewer, "/peep\r")
        #expect(type(&viewer, "n").messages == [.command(.findNext)])
        #expect(type(&viewer, "N").messages == [.command(.findPrevious)])
        #expect(type(&viewer, "\u{1B}[110;2u").messages == [.command(.findPrevious)])
        #expect(type(&viewer, "/x\u{1B}").messages.isEmpty, "Esc while typing keeps the find")
        #expect(viewer.findActive)
        #expect(type(&viewer, "\u{1B}").messages == [.command(.endFind)])
        #expect(type(&viewer, "n").messages.isEmpty)
        #expect(type(&viewer, "\u{1B}").messages.isEmpty)
    }

    @Test("find: the query stops at the protocol's bound")
    func findLimit() {
        var (viewer, _) = showing()
        _ = type(&viewer, "/" + String(repeating: "é", count: PaneLimits.maximumFindQuery))
        let query = viewer.findInput ?? ""
        #expect(query.utf8.count <= PaneLimits.maximumFindQuery)
        #expect(query.utf8.count > PaneLimits.maximumFindQuery - 2)
        let sent = type(&viewer, "\r")
        #expect(sent.messages == [.command(.find(query))])
        #expect(throws: Never.self) { try sent.messages.first?.validate() }
    }

    @Test("? shows the keys; any key takes them down, and only Esc and ? do nothing else")
    func help() {
        var (viewer, _) = showing()
        let shown = type(&viewer, "?")
        #expect(statusText(shown)?.contains("j/k") == true)
        #expect(shown.messages.isEmpty)
        let scrolled = type(&viewer, "j")
        #expect(scrolled.messages == [.command(.scroll(.lineDown))])
        #expect(statusText(scrolled)?.contains(" Peep") == true)
        _ = type(&viewer, "?")
        #expect(type(&viewer, "?").messages.isEmpty)
        #expect(!viewer.showsHelp)
        _ = type(&viewer, "?")
        #expect(type(&viewer, "\u{1B}[27u").messages.isEmpty)
        #expect(!viewer.showsHelp)
    }
}
