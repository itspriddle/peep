import Foundation
import Testing

@testable import PeepCore

@Suite("Terminal color replies")
struct TerminalColorReplyTests {
    private func replies(_ text: String) -> [TerminalColorReply] {
        TerminalColorReply.replies(in: Array(text.utf8))
    }

    /// What Rex 1.0.1 answered in the M8 spike (#129), Solarized Dark.
    static let rexReplies =
        "\u{1B}]10;rgb:8383/9494/9696\u{1B}\\\u{1B}[?62;22c"
        + "\u{1B}]11;rgb:0000/2b2b/3636\u{1B}\\\u{1B}[?62;22c"
        + "\u{1B}]4;0;rgb:0707/3636/4242\u{1B}\\\u{1B}]4;1;rgb:dcdc/3232/2f2f\u{1B}\\"
        + "\u{1B}]4;4;rgb:2626/8b8b/d2d2\u{1B}\\\u{1B}]4;15;rgb:fdfd/f6f6/e3e3\u{1B}\\"
        + "\u{1B}[?997;1n\u{1B}[?62;22c"

    @Test("reads Rex's replies: foreground, background, palette, and color scheme")
    func rex() {
        #expect(
            replies(Self.rexReplies) == [
                .foreground(ThemeColor(0x83_94_96)),
                .background(ThemeColor(0x00_2B_36)),
                .palette(index: 0, color: ThemeColor(0x07_36_42)),
                .palette(index: 1, color: ThemeColor(0xDC_32_2F)),
                .palette(index: 4, color: ThemeColor(0x26_8B_D2)),
                .palette(index: 15, color: ThemeColor(0xFD_F6_E3)),
                .colorScheme(isDark: true),
            ])
        #expect(replies("\u{1B}[?997;2n") == [.colorScheme(isDark: false)])
    }

    @Test("takes BEL or ST, and 1 to 4 hex digits per channel, scaled to 8 bits")
    func forms() {
        #expect(replies("\u{1B}]11;rgb:ff/80/00\u{07}") == [.background(ThemeColor(0xFF_80_00))])
        #expect(replies("\u{1B}]11;rgb:f/8/0\u{07}") == [.background(ThemeColor(0xFF_88_00))])
        #expect(replies("\u{1B}]11;rgb:fff/800/000\u{07}") == [.background(ThemeColor(0xFF_80_00))])
        #expect(replies("\u{1B}]10;rgb:FFFF/0000/8080\u{1B}\\") == [.foreground(ThemeColor(0xFF_00_80))])
    }

    @Test("skips keys, mouse reports, and other replies around them")
    func mixedInput() {
        let input = "j\u{1B}[<0;10;20M\u{1B}[A\u{1B}]11;rgb:00/00/00\u{07}k\u{1B}_Gi=1;OK\u{1B}\\"
        #expect(replies(input) == [.background(ThemeColor(0))])
    }

    @Test(
        "refuses malformed and hostile replies",
        arguments: [
            "\u{1B}]11;rgb:00/00\u{07}",  // two channels
            "\u{1B}]11;rgb:00/00/00/00\u{07}",
            "\u{1B}]11;rgb:00000/00/00\u{07}",  // five digits
            "\u{1B}]11;rgb:/00/00\u{07}",
            "\u{1B}]11;rgb:0g/00/00\u{07}",
            "\u{1B}]11;rgb:-1/00/00\u{07}",
            "\u{1B}]11;#000000\u{07}",
            "\u{1B}]11;rgba:00/00/00/00\u{07}",
            "\u{1B}]11;rgb:00/00/00",  // unterminated
            "\u{1B}]11;rgb:00/00/00\u{1B}X",
            "\u{1B}]12;rgb:00/00/00\u{07}",  // cursor color: not asked for
            "\u{1B}]4;256;rgb:00/00/00\u{07}",
            "\u{1B}]4;-1;rgb:00/00/00\u{07}",
            "\u{1B}]4;0001;rgb:00/00/00\u{07}",
            "\u{1B}]4;1;2;rgb:00/00/00\u{07}",
            "\u{1B}]10;rgb:00/00/00;x\u{07}",
            "\u{1B}]11;rgb:\u{FF11}\u{FF11}/00/00\u{07}",  // fullwidth digits
            "\u{1B}]11;" + String(repeating: "a", count: 10_000) + "\u{07}",
            "\u{1B}[?997;3n",
            "\u{1B}[?997;1",
            "\u{1B}",
            "",
        ])
    func refuses(_ input: String) {
        #expect(replies(input).isEmpty)
    }

    @Test("a refused reply doesn't hide the next one")
    func resumes() {
        let input = "\u{1B}]11;rgb:00/00\u{1B}]10;rgb:ff/ff/ff\u{07}"
        #expect(replies(input) == [.foreground(ThemeColor(0xFF_FF_FF))])
    }

    @Test("builds a palette from replies, with xterm's colors for missing entries")
    func palette() throws {
        let palette = try #require(TerminalPalette(replies: replies(Self.rexReplies)))
        #expect(palette.foreground == ThemeColor(0x83_94_96))
        #expect(palette.background == ThemeColor(0x00_2B_36))
        #expect(palette.ansi.count == 16)
        #expect(palette.red == ThemeColor(0xDC_32_2F))
        #expect(palette.blue == ThemeColor(0x26_8B_D2))
        #expect(palette.green == TerminalPalette.xtermANSI[2])
        #expect(palette.ansi[15] == ThemeColor(0xFD_F6_E3))
        #expect(TerminalPalette(replies: [.foreground(ThemeColor(0))]) == nil)
        #expect(TerminalPalette(replies: [.background(ThemeColor(0))]) == nil)
    }

    @Test("a palette keeps exactly 16 ANSI colors")
    func ansiCount() {
        let short = TerminalPalette(foreground: .white, background: .black, ansi: [ThemeColor(1)])
        #expect(short.ansi.count == 16)
        #expect(short.ansi[0] == ThemeColor(1))
        #expect(short.ansi[1] == TerminalPalette.xtermANSI[1])
        let long = TerminalPalette(foreground: .white, background: .black, ansi: Array(repeating: .white, count: 40))
        #expect(long.ansi.count == 16)
    }
}
