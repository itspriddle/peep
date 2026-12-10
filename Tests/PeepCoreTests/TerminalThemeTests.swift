import Foundation
import Testing

@testable import PeepCore

@Suite("Terminal theme")
struct TerminalThemeTests {
    /// Rex's Solarized Dark, from the M8 spike (#129).
    static let solarizedDark = TerminalPalette(
        foreground: ThemeColor(0x83_94_96), background: ThemeColor(0x00_2B_36),
        ansi: [
            0x07_36_42, 0xDC_32_2F, 0x85_99_00, 0xB5_89_00, 0x26_8B_D2, 0xD3_36_82, 0x2A_A1_98, 0xEE_E8_D5,
            0x00_2B_36, 0xCB_4B_16, 0x58_6E_75, 0x65_7B_83, 0x83_94_96, 0x6C_71_C4, 0x93_A1_A1, 0xFD_F6_E3,
        ].map(ThemeColor.init))

    /// A light terminal with xterm's palette, whose yellow and cyan barely show on white.
    static let xtermLight = TerminalPalette(foreground: ThemeColor(0), background: ThemeColor(0xFF_FF_FF))

    /// Blue on blue: every ANSI color the background.
    static let blueOnBlue = TerminalPalette(
        foreground: ThemeColor(0x00_00_AA), background: ThemeColor(0x00_00_AA),
        ansi: Array(repeating: ThemeColor(0x00_00_AA), count: 16))

    static let palettes: [(name: String, palette: TerminalPalette)] = [
        ("solarized-dark", solarizedDark), ("xterm-light", xtermLight),
    ]

    @Test("matches the recorded colors", arguments: palettes.map(\.name))
    func snapshot(_ name: String) throws {
        let palette = try #require(Self.palettes.first { $0.name == name }).palette
        let colors = TerminalThemeColors(palette)
        let css = colors.variables + "\n" + HighlightPalette.stylesheet(light: colors.highlight, dark: nil) + "\n"
        if ProcessInfo.processInfo.environment["PEEP_RECORD_SNAPSHOTS"] != nil {
            let source = URL(filePath: #filePath).deletingLastPathComponent()
                .appending(components: "Fixtures", "terminal-theme", "\(name).css")
            try css.write(to: source, atomically: true, encoding: .utf8)
            return
        }
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "css", subdirectory: "Fixtures/terminal-theme"))
        #expect(css == (try String(contentsOf: url, encoding: .utf8)))
    }

    @Test("is the GitHub theme in the terminal's colors, one appearance, no print rules")
    func shape() {
        let theme = Theme.terminal(Self.solarizedDark)
        #expect(theme.id == Theme.terminalID)
        #expect(theme.background == ThemeBackground(light: ThemeColor(0x00_2B_36), dark: ThemeColor(0x00_2B_36)))
        #expect(theme.stylesheet.hasPrefix(Theme.github.stylesheet))
        #expect(theme.stylesheet.contains("color-scheme: dark;"))
        #expect(theme.printStylesheet == nil)
        #expect(Theme.terminal(Self.xtermLight).stylesheet.contains("color-scheme: light;"))
        #expect(!ThemeRegistry.bundled.themes.contains { $0.id == Theme.terminalID })
    }

    @Test(
        "text and accents read on the background, whatever the palette",
        arguments: [solarizedDark, xtermLight, blueOnBlue])
    func contrast(_ palette: TerminalPalette) {
        let colors = TerminalThemeColors(palette)
        let background = palette.background
        #expect(colors.foreground.contrastRatio(with: background) >= TerminalThemeColors.textContrast)
        for color in [colors.accent, colors.muted, colors.danger, colors.success, colors.attention, colors.done] {
            #expect(color.contrastRatio(with: background) >= TerminalThemeColors.accentContrast, "\(color.hex)")
        }
    }

    @Test("writes colors only as hex: no reported value reaches the CSS as text")
    func onlyHex() throws {
        let colors = TerminalThemeColors(Self.solarizedDark)
        let css = colors.variables + HighlightPalette.stylesheet(light: colors.highlight, dark: nil)
        let values = css.split(separator: "\n").compactMap { line -> Substring? in
            guard let colon = line.firstIndex(of: ":"), line.contains("--") || line.contains("color") else {
                return nil
            }
            return line[line.index(after: colon)...]
        }
        #expect(!values.isEmpty)
        let hex = try Regex("^#[0-9a-f]{6}$")
        for value in values {
            for part in value.split(whereSeparator: { " ;}".contains($0) }) where part.hasPrefix("#") {
                #expect(part.wholeMatch(of: hex) != nil, "\(part)")
            }
        }
    }

    @Test("palettes round-trip as JSON and refuse anything but 16 #rrggbb colors")
    func codable() throws {
        let data = try JSONEncoder().encode(Self.solarizedDark)
        #expect(try JSONDecoder().decode(TerminalPalette.self, from: data) == Self.solarizedDark)
        let sixteen = Array(repeating: "\"#000000\"", count: 16).joined(separator: ",")
        let fifteen = Array(repeating: "\"#000000\"", count: 15).joined(separator: ",")
        let bad = [
            ##"{"foreground":"#fff","background":"#000000","ansi":[\##(sixteen)]}"##,
            ##"{"foreground":"red","background":"#000000","ansi":[\##(sixteen)]}"##,
            ##"{"foreground":"#ffffff;}","background":"#000000","ansi":[\##(sixteen)]}"##,
            ##"{"foreground":"#ffffff","background":"#000000","ansi":[\##(fifteen)]}"##,
            ##"{"foreground":"#ffffff","background":"#000000"}"##,
        ]
        for json in bad {
            #expect(throws: DecodingError.self, "\(json)") {
                try JSONDecoder().decode(TerminalPalette.self, from: Data(json.utf8))
            }
        }
    }

    @Test("contrast ratio follows WCAG")
    func contrastRatio() {
        #expect(ThemeColor.black.contrastRatio(with: .white) == 21)
        #expect(ThemeColor.white.contrastRatio(with: .white) == 1)
        #expect(abs(ThemeColor(0x76_76_76).contrastRatio(with: .white) - 4.54) < 0.01)
    }
}
