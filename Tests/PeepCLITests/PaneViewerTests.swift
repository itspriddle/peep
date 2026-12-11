import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

@Suite("Pane viewer")
struct PaneViewerTests {
    /// Rex's pane from the spike: 39 rows of 33 px, 49 columns of 16 px.
    static let geometry = PaneViewer.Geometry(rows: 39, columns: 49, pixelWidth: 784, pixelHeight: 1287)
    static let tile = PaneConversation.tileHeight

    private func viewer(theme: String? = nil) -> PaneViewer {
        PaneViewer(file: "/docs/README.md", opener: "block:1", themeID: theme, geometry: Self.geometry, scale: 2)
    }

    func replies(_ viewer: inout PaneViewer, _ text: String) -> PaneViewer.Output {
        var parser = TerminalInputParser()
        return viewer.receive(parser.read(Array(text.utf8)), pending: false, now: 1)
    }

    /// A viewer showing a page of `height` pixels, generation 1.
    func showing(height: Int = 10_000) -> (PaneViewer, PaneViewer.Output) {
        var viewer = viewer()
        _ = viewer.start(now: 0)
        _ = replies(&viewer, "\u{1B}]10;rgb:ff/ff/ff\u{1B}\\\u{1B}]11;rgb:00/00/00\u{1B}\\\u{1B}[?62c")
        let output = viewer.receive(
            .document(
                PaneDocument(
                    generation: 1, pixelWidth: 784, pixelHeight: height, file: "/docs/README.md", title: "Peep", top: 0
                )))
        return (viewer, output)
    }

    func tile(_ index: Int, generation: Int = 1, links: [PaneLink] = []) -> PaneMessage {
        .tile(
            PaneTile(
                generation: generation, top: index * Self.tile, width: 784, height: Self.tile,
                sharedMemoryName: "/peep1-\(index)", links: links))
    }

    @Test("starts with the terminal modes and the color queries, then opens once the terminal answers")
    func opening() {
        var viewer = viewer()
        let start = viewer.start(now: 0)
        #expect(start.terminal.hasPrefix(TerminalModes.enter))
        #expect(start.terminal.contains(PaneViewer.queries))
        #expect(start.messages.isEmpty)
        let output = replies(
            &viewer,
            "\u{1B}]10;rgb:83/94/96\u{1B}\\\u{1B}]11;rgb:00/2b/36\u{1B}\\\u{1B}]4;4;rgb:26/8b/d2\u{1B}\\"
                + "\u{1B}[?997;1n\u{1B}[?62;22c")
        guard case .open(let open) = output.messages.first else {
            Issue.record("no open: \(output.messages)")
            return
        }
        #expect(open.file == "/docs/README.md")
        #expect(open.opener == "block:1")
        #expect(open.size == PaneSize(pixelWidth: 784, pixelHeight: 38 * 33, scale: 2))
        #expect(open.theme.palette?.background == ThemeColor(0x00_2B_36))
        #expect(open.theme.palette?.blue == ThemeColor(0x26_8B_D2))
        #expect(open.theme.isDark)
        #expect(viewer.phase == .opening)
    }

    @Test("opens anyway when the terminal doesn't answer, and sends --theme instead of colors")
    func silentTerminal() {
        var viewer = viewer(theme: "serif")
        _ = viewer.start(now: 0)
        var parser = TerminalInputParser()
        #expect(viewer.tick(now: 0.1, parser: &parser).messages.isEmpty)
        let output = viewer.tick(now: 1, parser: &parser)
        guard case .open(let open) = output.messages.first else {
            Issue.record("no open")
            return
        }
        #expect(open.theme == PaneTheme(themeID: "serif", palette: nil, isDark: true))
    }

    @Test("asks for the visible tiles and one more, then places each as it arrives")
    func tiles() throws {
        var (viewer, output) = showing()
        #expect(
            output.messages == [
                .requestTiles(PaneTileRequest(generation: 1, top: 0, bottom: 1024)),
                .requestTiles(PaneTileRequest(generation: 1, top: 1024, bottom: 2048)),
                .requestTiles(PaneTileRequest(generation: 1, top: 2048, bottom: 3072)),
            ])
        let first = viewer.receive(tile(0))
        #expect(first.terminal.contains("a=t,q=1,f=32,t=s,i=16777216,s=784,v=1024,S=3211264;"))
        #expect(first.terminal.contains(Data("/peep1-0".utf8).base64EncodedString()))
        #expect(first.terminal.contains("\u{1B}[1;1H\u{1B}_Ga=p,q=1,i=16777216,p=1,x=0,y=0,w=784,h=1024,C=1"))
        // The second tile starts 1024 px down: row 32 (1024 / 33 = 31 rest 1), 1 px into it,
        // and is cut at the status line (38 rows × 33 = 1254 px).
        let second = viewer.receive(tile(1))
        #expect(second.terminal.contains("\u{1B}[32;1H\u{1B}_Ga=p,q=1,i=16777217,p=1,x=0,y=0,w=784,h=230,C=1,Y=1"))
    }

    @Test("scrolls by moving placements, without asking again for tiles it has")
    func scrolling() {
        var (viewer, _) = showing()
        _ = viewer.receive(tile(0))
        _ = viewer.receive(tile(1))
        _ = viewer.receive(tile(2))
        var parser = TerminalInputParser()
        let down = viewer.receive(parser.read(Array("j".utf8)), pending: false, now: 2)
        #expect(viewer.top == 66)
        #expect(down.terminal.contains("i=16777216,p=1,x=0,y=66,w=784,h=958"))
        #expect(down.messages.isEmpty)
        let end = viewer.receive(parser.read(Array("G".utf8)), pending: false, now: 2)
        #expect(viewer.top == 10_000 - 38 * 33)
        #expect(end.messages.contains(.requestTiles(PaneTileRequest(generation: 1, top: 8192, bottom: 9216))))
        #expect(end.terminal.contains("a=d,q=1,d=I,i=16777216"), "far tiles are freed")
        _ = viewer.receive(parser.read(Array("g".utf8)), pending: false, now: 2)
        #expect(viewer.top == 0)
    }

    @Test("a new generation keeps stale tiles on screen until their replacements come, and drops stale arrivals")
    func generations() {
        var (viewer, _) = showing()
        _ = viewer.receive(tile(0))
        let reload = viewer.receive(
            .document(
                PaneDocument(
                    generation: 2, pixelWidth: 784, pixelHeight: 9000, file: "/docs/README.md", title: "", top: 0)
            ))
        #expect(reload.messages.first == .requestTiles(PaneTileRequest(generation: 2, top: 0, bottom: 1024)))
        #expect(viewer.tiles[0]?.generation == 1)
        let stale = viewer.receive(tile(1, generation: 1))
        #expect(stale.unlink == ["/peep1-1"])
        #expect(stale.terminal.isEmpty)
        let fresh = viewer.receive(tile(0, generation: 2))
        #expect(fresh.terminal.contains("a=d,q=1,d=I,i=16777216"), "the stale image is freed")
        #expect(viewer.tiles[0]?.generation == 2)
    }

    @Test("clicks and hovers use page coordinates; a drag isn't a click")
    func pointer() {
        var (viewer, _) = showing()
        let link = PaneLink(left: 100, top: 1100, width: 200, height: 40, url: "https://peep.now/")
        _ = viewer.receive(tile(1, links: [link]))
        var parser = TerminalInputParser()
        func send(_ text: String) -> PaneViewer.Output {
            viewer.receive(parser.read(Array(text.utf8)), pending: false, now: 2)
        }
        _ = send("j")  // top = 66
        let hover = send("\u{1B}[<35;151;1051M")  // page (150, 1116)
        #expect(hover.terminal.contains("https://peep.now/"))
        #expect(hover.terminal.contains("\u{1B}]22;pointer"))
        let click = send("\u{1B}[<0;151;1051M\u{1B}[<0;153;1052m")
        #expect(click.messages == [.click(PanePoint(generation: 1, left: 152, top: 1117))])
        let drag = send("\u{1B}[<0;151;1051M\u{1B}[<0;251;1051m")
        #expect(drag.messages.isEmpty)
        let status = send("\u{1B}[<0;10;1280M\u{1B}[<0;10;1280m")
        #expect(status.messages.isEmpty, "the status line isn't the page")
    }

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
        #expect(send("o").messages == [.command(.popOut(top: 0))])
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

    @Test("an appearance change and r ask for the colors again and send them as a theme")
    func requery() {
        var (viewer, _) = showing()
        let change = replies(&viewer, "\u{1B}[?997;2n")
        #expect(change.terminal.contains(PaneViewer.queries))
        let answer = replies(
            &viewer, "\u{1B}]10;rgb:00/00/00\u{1B}\\\u{1B}]11;rgb:ff/ff/ff\u{1B}\\\u{1B}[?997;2n\u{1B}[?62c")
        guard case .theme(let theme) = answer.messages.first else {
            Issue.record("no theme: \(answer.messages)")
            return
        }
        #expect(theme.palette?.background == ThemeColor(0xFF_FF_FF))
        #expect(!theme.isDark)
        var parser = TerminalInputParser()
        #expect(
            viewer.receive(parser.read(Array("r".utf8)), pending: false, now: 4).terminal.contains(PaneViewer.queries))
    }

    @Test("a resize redraws at once and tells the app after a pause")
    func resize() {
        var (viewer, _) = showing()
        let output = replies(&viewer, "\u{1B}[48;20;30;660;480t")
        #expect(output.terminal.contains("\u{1B}[2J"))
        #expect(output.messages.isEmpty)
        var parser = TerminalInputParser()
        let later = viewer.tick(now: 2, parser: &parser)
        #expect(later.messages == [.resize(PaneSize(pixelWidth: 480, pixelHeight: 19 * 33, scale: 2))])
    }

    @Test("the status line strips control characters from titles and messages")
    func statusLine() {
        var (viewer, _) = showing()
        let output = viewer.receive(.status("evil\u{1B}]52;c;AAAA\u{07}\u{9B}2J"))
        #expect(!output.terminal.contains("\u{1B}]52"))
        #expect(!output.terminal.contains("\u{9B}"))
        #expect(TerminalText.printable("a\u{1B}b\u{85}c\u{2028}d") == "a b c d")
    }

    @Test("a failure before the first page quits with it; after, it's a status")
    func failures() {
        var opening = viewer()
        _ = opening.start(now: 0)
        #expect(opening.receive(.failure("The file couldn't be read.")).quit == .failure("The file couldn't be read."))
        var (viewer, _) = showing()
        let later = viewer.receive(.failure("Reload failed."))
        #expect(later.quit == nil)
        #expect(later.terminal.contains("Reload failed."))
    }

    @Test("graphics errors show in the status line")
    func graphicsError() {
        var (viewer, _) = showing()
        #expect(replies(&viewer, "\u{1B}_Gi=5;ENOENT:gone\u{1B}\\").terminal.contains("Graphics error: ENOENT:gone"))
        #expect(replies(&viewer, "\u{1B}_Gi=5;EINVAL: invalid data\u{1B}\\").terminal.contains("EINVAL"))
    }
}

extension PaneViewerTests {
    @Test("a tile the terminal dropped for room is asked for again, without an error")
    func droppedTile() {
        var (viewer, _) = showing()
        _ = viewer.receive(tile(0))
        _ = viewer.receive(tile(1))
        let imageID = try? #require(viewer.tiles[0]?.imageID)
        let output = replies(&viewer, "\u{1B}_Gi=\(imageID ?? 0),p=1;ENOENT: image not found\u{1B}\\")
        #expect(!output.terminal.contains("Graphics error"))
        #expect(viewer.tiles[0] == nil)
        #expect(output.messages == [.requestTiles(PaneTileRequest(generation: 1, top: 0, bottom: Self.tile))])
        #expect(viewer.statusMessage == nil)
    }

    @Test("a tile freed for being far away is asked for again when it comes back into view")
    func farTileReturns() {
        var (viewer, _) = showing(height: 20 * Self.tile)
        _ = viewer.receive(tile(0))
        _ = viewer.receive(tile(1))
        var output = PaneViewer.Output()
        viewer.scroll(to: 15 * Self.tile, into: &output)
        #expect(viewer.tiles[0] == nil)
        output = PaneViewer.Output()
        viewer.scroll(to: 0, into: &output)
        #expect(output.messages.contains(.requestTiles(PaneTileRequest(generation: 1, top: 0, bottom: Self.tile))))
    }

    @Test("tells the app where the view is once scrolling settles, so reloads keep the place")
    func scrollReport() {
        var (viewer, _) = showing()
        var parser = TerminalInputParser()
        _ = viewer.receive(parser.read(Array("jjj".utf8)), pending: false, now: 2)
        #expect(viewer.deadlines.scroll == 2 + PaneViewer.scrollReportDelay)
        _ = viewer.receive(parser.read(Array("j".utf8)), pending: false, now: 2.1)
        #expect(viewer.tick(now: 2.2, parser: &parser).messages.isEmpty)
        #expect(viewer.tick(now: 2.3, parser: &parser).messages == [.command(.scrolled(top: 4 * 66))])
        #expect(viewer.deadlines.scroll == nil)
        _ = viewer.receive(parser.read(Array("jk".utf8)), pending: false, now: 3)
        #expect(viewer.tick(now: 4, parser: &parser).messages.isEmpty, "back where the app knows")
        _ = viewer.receive(parser.read(Array("j".utf8)), pending: false, now: 5)
        _ = viewer.receive(
            .document(
                PaneDocument(
                    generation: 2, pixelWidth: 784, pixelHeight: 10_000, file: "/docs/README.md", title: "", top: 500)
            ))
        #expect(viewer.top == 500)
        #expect(viewer.tick(now: 6, parser: &parser).messages.isEmpty, "the app's own top needs no report")
    }
}
