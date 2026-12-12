import Foundation

/// Text for the pane's screen and status line (#133). Titles, links, and messages come from
/// documents and the app, so they're made printable and cut to the row before they're written.
enum TerminalText {
    /// `text` without control characters (C0, DEL, C1) or line and paragraph separators, so a
    /// document title or link can't move the cursor or start an escape sequence.
    static func printable(_ text: String) -> String {
        String(
            String.UnicodeScalarView(
                text.unicodeScalars.map { scalar in
                    switch scalar.value {
                    case 0x00..<0x20, 0x7F...0x9F, 0x2028, 0x2029: " "
                    default: scalar
                    }
                }))
    }

    /// The columns `character` takes in a terminal: 2 for East Asian wide and fullwidth
    /// characters and emoji, else 1. An approximation (no table of ambiguous widths), erring
    /// wide: a zero-width character counts 1, so a row is at worst a little short, never long.
    static func width(of character: Character) -> Int {
        guard let first = character.unicodeScalars.first else {
            return 0
        }
        if character.unicodeScalars.contains(where: \.properties.isEmojiPresentation)
            || (first.properties.isEmoji && character.unicodeScalars.contains("\u{FE0F}"))
        {
            return 2
        }
        return wideRanges.contains { $0.contains(first.value) } ? 2 : 1
    }

    /// The columns `text` takes.
    static func width(of text: some StringProtocol) -> Int {
        text.reduce(0) { $0 + width(of: $1) }
    }

    /// The longest start of `text` that fits in `columns`.
    static func prefix(_ text: some StringProtocol, columns: Int) -> String {
        var used = 0
        var result = ""
        for character in text {
            let width = width(of: character)
            guard used + width <= columns else {
                break
            }
            used += width
            result.append(character)
        }
        return result
    }

    /// The longest end of `text` that fits in `columns` (a find query longer than the row shows
    /// its end, where the typing is).
    static func suffix(_ text: some StringProtocol, columns: Int) -> String {
        var used = 0
        var result: [Character] = []
        for character in text.reversed() {
            let width = width(of: character)
            guard used + width <= columns else {
                break
            }
            used += width
            result.append(character)
        }
        return String(result.reversed())
    }

    /// `text` in lines of at most `columns`, broken at spaces (a longer word is cut), and at most
    /// `limit` lines, the last ending in `…` when text is left over.
    static func wrap(_ text: String, columns: Int, limit: Int) -> [String] {
        guard columns > 0, limit > 0 else {
            return []
        }
        var lines: [String] = []
        var line = ""
        for word in text.split(separator: " ") {
            var word = Substring(word)
            while !word.isEmpty {
                let joined = line.isEmpty ? String(word) : line + " " + word
                if width(of: joined) <= columns {
                    line = joined
                    word = ""
                } else if line.isEmpty {
                    let piece = prefix(word, columns: columns)
                    lines.append(piece.isEmpty ? String(word.prefix(1)) : piece)
                    word = word.dropFirst(max(piece.count, 1))
                } else {
                    lines.append(line)
                    line = ""
                }
            }
        }
        if !line.isEmpty {
            lines.append(line)
        }
        guard lines.count > limit else {
            return lines
        }
        let last = prefix(lines[limit - 1], columns: columns - 1) + "…"
        return Array(lines.prefix(limit - 1)) + [last]
    }

    /// East Asian Wide and Fullwidth blocks (UAX #11), roughly.
    private static let wideRanges: [ClosedRange<UInt32>] = [
        0x1100...0x115F, 0x231A...0x231B, 0x2329...0x232A, 0x2E80...0x303E, 0x3041...0x33FF,
        0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3,
        0xF900...0xFAFF, 0xFE10...0xFE19, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6,
        0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x2FFFD, 0x30000...0x3FFFD,
    ]
}
