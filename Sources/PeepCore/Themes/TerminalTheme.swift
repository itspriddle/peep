import Foundation

/// A terminal's colors: foreground, background, and the 16 ANSI colors, as `peep rex view`
/// reads them from the pane (`TerminalColorReply`) for the terminal theme (M8, #131).
public struct TerminalPalette: Sendable, Equatable {
    public var foreground: ThemeColor
    public var background: ThemeColor
    /// ANSI colors 0-15 (black, red, green, yellow, blue, magenta, cyan, white, then the bright
    /// variants). Always 16.
    public private(set) var ansi: [ThemeColor]

    /// xterm's default ANSI colors, for entries a terminal doesn't report.
    public static let xtermANSI: [ThemeColor] = [
        0x00_00_00, 0xCD_00_00, 0x00_CD_00, 0xCD_CD_00, 0x00_00_EE, 0xCD_00_CD, 0x00_CD_CD, 0xE5_E5_E5,
        0x7F_7F_7F, 0xFF_00_00, 0x00_FF_00, 0xFF_FF_00, 0x5C_5C_FF, 0xFF_00_FF, 0x00_FF_FF, 0xFF_FF_FF,
    ].map(ThemeColor.init)

    /// A palette; `ansi` past 16 entries is ignored and missing entries are xterm's.
    public init(foreground: ThemeColor, background: ThemeColor, ansi: [ThemeColor] = []) {
        self.foreground = foreground
        self.background = background
        self.ansi = Array(ansi.prefix(16)) + Self.xtermANSI.dropFirst(min(ansi.count, 16))
    }

    /// The palette the replies describe, or nil without both a foreground and a background. A
    /// later reply for the same color wins.
    public init?(replies: [TerminalColorReply]) {
        var foreground: ThemeColor?
        var background: ThemeColor?
        var ansi = Self.xtermANSI
        for reply in replies {
            switch reply {
            case .foreground(let color): foreground = color
            case .background(let color): background = color
            case .palette(let index, let color) where index < 16: ansi[index] = color
            case .palette, .colorScheme: break
            }
        }
        guard let foreground, let background else {
            return nil
        }
        self.init(foreground: foreground, background: background, ansi: ansi)
    }

    public var red: ThemeColor { ansi[1] }
    public var green: ThemeColor { ansi[2] }
    public var yellow: ThemeColor { ansi[3] }
    public var blue: ThemeColor { ansi[4] }
    public var magenta: ThemeColor { ansi[5] }
    public var cyan: ThemeColor { ansi[6] }
}

extension TerminalPalette: Codable {
    private enum CodingKeys: String, CodingKey {
        case foreground, background, ansi
    }

    /// Colors as `#rrggbb` strings; anything else, or other than 16 ANSI colors, fails.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func color(_ text: String, _ key: CodingKeys) throws -> ThemeColor {
            guard text.count == 7, let color = ThemeColor(hex: text) else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container, debugDescription: "Not a #rrggbb color.")
            }
            return color
        }
        let ansi = try container.decode([String].self, forKey: .ansi)
        guard ansi.count == 16 else {
            throw DecodingError.dataCorruptedError(
                forKey: .ansi, in: container, debugDescription: "Expected 16 ANSI colors.")
        }
        self.init(
            foreground: try color(container.decode(String.self, forKey: .foreground), .foreground),
            background: try color(container.decode(String.self, forKey: .background), .background),
            ansi: try ansi.map { try color($0, .ansi) })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(foreground.hex, forKey: .foreground)
        try container.encode(background.hex, forKey: .background)
        try container.encode(ansi.map(\.hex), forKey: .ansi)
    }
}

extension Theme {
    /// The id of every terminal theme. Not in `ThemeRegistry`: a terminal theme exists only for
    /// the pane whose colors made it.
    public static let terminalID = "terminal"

    /// A theme in a terminal's colors, for Rex panes (M8): the GitHub theme's layout and CSS with
    /// its color variables set from `palette`, in one appearance (the terminal's), and
    /// highlight.js tokens in the ANSI colors.
    ///
    /// Every color in the CSS is written from a `ThemeColor` (`hex`), so nothing a terminal
    /// reports reaches the stylesheet as text. ANSI colors too close to the background (a blue
    /// on a blue background) are moved toward the foreground until they read. Terminal themes
    /// have no print stylesheet: panes never print.
    public static func terminal(_ palette: TerminalPalette) -> Theme {
        let colors = TerminalThemeColors(palette)
        return Theme(
            id: terminalID,
            displayName: "Terminal",
            background: ThemeBackground(light: palette.background, dark: palette.background),
            stylesheet: GitHubMarkdownCSS.stylesheet + "\n" + GitHubTheme.stylesheet + "\n" + colors.variables,
            highlightStylesheet: HighlightPalette.stylesheet(light: colors.highlight, dark: nil))
    }
}

/// The colors a terminal theme derives from its palette.
struct TerminalThemeColors {
    /// The contrast an ANSI-derived color (links, alerts, code tokens) needs against the
    /// background: WCAG's for large text and interface parts. The palette is the reader's own and
    /// reads in their terminal, so it's kept unless it's nearly invisible. Body text needs
    /// `textContrast`.
    static let accentContrast = 3.0
    static let textContrast = 4.5

    let palette: TerminalPalette
    let isDark: Bool
    let foreground: ThemeColor
    let muted: ThemeColor
    let accent: ThemeColor
    let danger: ThemeColor
    let success: ThemeColor
    let attention: ThemeColor
    let done: ThemeColor
    /// White on a dark background, black on a light one: what colors move toward to stand out.
    let extreme: ThemeColor

    init(_ palette: TerminalPalette) {
        self.palette = palette
        let background = palette.background
        let isDark = background.isDark
        let foreground = Self.readable(
            palette.foreground, on: background, toward: isDark ? .white : .black, contrast: Self.textContrast)
        self.extreme = isDark ? .white : .black
        let extreme = self.extreme
        func readable(_ color: ThemeColor) -> ThemeColor {
            Self.readable(color, on: background, toward: extreme, contrast: Self.accentContrast)
        }
        self.isDark = isDark
        self.foreground = foreground
        muted = readable(foreground.mixed(with: background, fraction: 0.35))
        accent = readable(palette.blue)
        danger = readable(palette.red)
        success = readable(palette.green)
        attention = readable(palette.yellow)
        done = readable(palette.magenta)
    }

    /// `color` moved toward `target` in steps of a tenth until it has `contrast` against `background` (or
    /// is `target`).
    static func readable(_ color: ThemeColor, on background: ThemeColor, toward target: ThemeColor, contrast: Double)
        -> ThemeColor
    {
        var fraction = 0.0
        var result = color
        while result.contrastRatio(with: background) < contrast, fraction < 1 {
            fraction += 0.1
            result = color.mixed(with: target, fraction: fraction)
        }
        return result
    }

    /// `color` laid over the background at `fraction`.
    func tint(_ color: ThemeColor, _ fraction: Double) -> String {
        palette.background.mixed(with: color, fraction: fraction).hex
    }

    /// The GitHub CSS's color variables, set without a `prefers-color-scheme` split: this
    /// stylesheet comes after the vendored one, with the same specificity, so it wins in either
    /// appearance.
    var variables: String {
        """
        .markdown-body {
          color-scheme: \(isDark ? "dark" : "light");
          --fgColor-default: \(foreground.hex);
          --fgColor-muted: \(muted.hex);
          --fgColor-accent: \(accent.hex);
          --fgColor-danger: \(danger.hex);
          --fgColor-success: \(success.hex);
          --fgColor-attention: \(attention.hex);
          --fgColor-done: \(done.hex);
          --bgColor-default: \(palette.background.hex);
          --bgColor-muted: \(tint(foreground, 0.06));
          --bgColor-neutral-muted: \(tint(foreground, 0.14));
          --bgColor-attention-muted: \(tint(attention, 0.18));
          --borderColor-default: \(tint(foreground, 0.22));
          --borderColor-muted: \(tint(foreground, 0.16));
          --borderColor-neutral-muted: \(tint(foreground, 0.16));
          --borderColor-accent-emphasis: \(accent.hex);
          --borderColor-attention-emphasis: \(attention.hex);
          --borderColor-danger-emphasis: \(danger.hex);
          --borderColor-done-emphasis: \(done.hex);
          --borderColor-success-emphasis: \(success.hex);
          --focus-outlineColor: \(accent.hex);
        }
        """
    }

    /// highlight.js tokens in the ANSI colors, the way terminal editors usually color code.
    var highlight: HighlightPalette {
        func readable(_ color: ThemeColor) -> String {
            Self.readable(color, on: palette.background, toward: extreme, contrast: Self.accentContrast).hex
        }
        return HighlightPalette(
            keyword: readable(palette.magenta),
            title: readable(palette.blue),
            constant: readable(palette.cyan),
            string: readable(palette.green),
            builtIn: readable(palette.yellow),
            comment: muted.hex,
            tag: readable(palette.red),
            plain: foreground.hex,
            section: readable(palette.blue),
            bullet: readable(palette.yellow),
            addition: (readable(palette.green), tint(palette.green, 0.15)),
            deletion: (readable(palette.red), tint(palette.red, 0.15)))
    }
}

extension ThemeColor {
    static let white = ThemeColor(0xFF_FF_FF)
    static let black = ThemeColor(0)
}
