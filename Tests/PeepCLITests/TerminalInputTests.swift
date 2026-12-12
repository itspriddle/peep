import Foundation
import PeepCore
import Testing

@testable import PeepCLIKit

@Suite("Terminal input")
struct TerminalInputTests {
    private func events(_ text: String) -> [TerminalEvent] {
        var parser = TerminalInputParser()
        return parser.read(Array(text.utf8))
    }

    private func key(_ name: TerminalKey.Name, shift: Bool = false, control: Bool = false, command: Bool = false)
        -> TerminalEvent
    {
        .key(TerminalKey(name, shift: shift, control: control, command: command))
    }

    @Test("reads characters, control keys, and UTF-8")
    func characters() {
        #expect(events("jk") == [key(.character("j")), key(.character("k"))])
        #expect(events("\r\t\u{7F}") == [key(.enter), key(.tab), key(.backspace)])
        #expect(events("\u{03}") == [key(.character("c"), control: true)])
        #expect(events("é→") == [key(.character("é")), key(.character("→"))])
    }

    @Test("reads arrows, Home/End, and Page Up/Down in their CSI, SS3, and tilde forms")
    func navigation() {
        #expect(
            events("\u{1B}[A\u{1B}[B\u{1B}OC\u{1B}OD") == [
                key(.upArrow), key(.downArrow), key(.rightArrow), key(.leftArrow),
            ])
        #expect(events("\u{1B}[H\u{1B}[F\u{1B}[1~\u{1B}[4~") == [key(.home), key(.end), key(.home), key(.end)])
        #expect(events("\u{1B}[5~\u{1B}[6~") == [key(.pageUp), key(.pageDown)])
        #expect(events("\u{1B}[1;2B") == [key(.downArrow, shift: true)])
    }

    @Test("reads kitty keyboard reports, with modifiers")
    func kitty() {
        #expect(events("\u{1B}[99;5u") == [key(.character("c"), control: true)])
        #expect(events("\u{1B}[102;9u") == [key(.character("f"), command: true)])
        #expect(events("\u{1B}[102;5u") == [key(.character("f"), control: true)])
        #expect(events("\u{1B}[32;2u") == [key(.character(" "), shift: true)])
        #expect(events("\u{1B}[27u\u{1B}[13u\u{1B}[127u") == [key(.escape), key(.enter), key(.backspace)])
        #expect(events("\u{1B}[13;2u") == [key(.enter, shift: true)])
        #expect(events("\u{1B}[57441u").isEmpty, "modifier keys and other private-use keys are dropped")
        #expect(events("\u{1B}[155u").isEmpty, "a C1 code isn't a character")
    }

    @Test("reads kitty's event types and lock modifiers without taking them for keys or modifiers")
    func kittyFields() {
        #expect(events("\u{1B}[99;5:1u") == [key(.character("c"), control: true)])
        #expect(events("\u{1B}[106;65u") == [key(.character("j"))], "caps lock")
        #expect(events("\u{1B}[106;129u") == [key(.character("j"))], "num lock")
        #expect(events("\u{1B}[106:74;1u") == [key(.character("j"))], "an alternate key")
    }

    @Test("reads a shifted letter as the capital, as a terminal sends it in text")
    func kittyShift() {
        #expect(events("\u{1B}[103;2u") == [key(.character("G"), shift: true)])
        #expect(events("\u{1B}[110;2u") == [key(.character("N"), shift: true)])
        #expect(events("G") == [key(.character("G"))])
    }

    @Test("reads kitty's keypad keys as the keys they stand for")
    func keypad() {
        #expect(
            events("\u{1B}[57399u\u{1B}[57413u\u{1B}[57412u") == [
                key(.character("0")), key(.character("+")), key(.character("-")),
            ])
        #expect(events("\u{1B}[57414u") == [key(.enter)])
        #expect(events("\u{1B}[57420u\u{1B}[57421u\u{1B}[57424u") == [key(.downArrow), key(.pageUp), key(.end)])
        #expect(events("\u{1B}[57425u").isEmpty, "keypad Insert means nothing here")
    }

    @Test("a lone Escape waits for more input, then is the Escape key")
    func escape() {
        var parser = TerminalInputParser()
        #expect(parser.read([0x1B]).isEmpty)
        #expect(parser.isPending)
        #expect(parser.flush() == [key(.escape)])
        #expect(!parser.isPending)
        #expect(parser.read([0x1B]).isEmpty)
        #expect(parser.read(Array("[A".utf8)) == [key(.upArrow)])
    }

    @Test("sequences split anywhere are reassembled")
    func pieces() {
        let text = "\u{1B}[1;5A\u{1B}]11;rgb:00/2b/36\u{1B}\\\u{1B}[48;39;49;1287;784t\u{1B}[99;5u"
        var parser = TerminalInputParser()
        var read: [TerminalEvent] = []
        for byte in text.utf8 {
            read += parser.read([byte])
        }
        #expect(read == events(text))
        #expect(read.count == 4)
    }

    @Test("reads Rex's replies: sizes, colors, device attributes")
    func replies() {
        #expect(
            events("\u{1B}[48;39;49;1287;784t") == [.resize(rows: 39, columns: 49, pixelHeight: 1287, pixelWidth: 784)])
        #expect(events("\u{1B}[6;33;16t") == [.cellSize(height: 33, width: 16)])
        #expect(events("\u{1B}]11;rgb:0000/2b2b/3636\u{1B}\\") == [.color(.background(ThemeColor(0x00_2B_36)))])
        #expect(events("\u{1B}[?997;2n") == [.color(.colorScheme(isDark: false))])
        #expect(events("\u{1B}[?62;22c") == [.deviceAttributes])
    }

    @Test(
        "drops what it doesn't know, and recovers",
        arguments: [
            "\u{1B}[999z", "\u{1B}[<1;2M", "\u{1B}[<-1;2;3M", "\u{1B}]52;c;AAAA\u{07}", "\u{1B}P1$r0m\u{1B}\\",
            "\u{1B}[48;1;2t", "\u{1B}_Xjunk\u{1B}\\", "\u{0}", "\u{1B}[\u{1}A",
            // The tile era's replies, which the viewer no longer asks for: mouse reports and
            // kitty graphics replies.
            "\u{1B}[<0;101;201M", "\u{1B}[<64;1;1m", "\u{1B}_Gi=41;OK\u{1B}\\", "\u{1B}[;;;u",
            "\u{1B}[99999999999999999999u",
        ])
    func unknown(_ text: String) {
        var parser = TerminalInputParser()
        let first = parser.read(Array(text.utf8))
        #expect(!first.contains { if case .key = $0 { false } else { true } } || first.isEmpty)
        #expect(parser.read(Array("q".utf8)).last == key(.character("q")))
    }

    @Test("a runaway sequence doesn't grow without bound")
    func runaway() {
        var parser = TerminalInputParser()
        _ = parser.read(Array("\u{1B}]".utf8) + Array(repeating: UInt8(ascii: "a"), count: 10_000))
        #expect(!parser.isPending)
    }
}
