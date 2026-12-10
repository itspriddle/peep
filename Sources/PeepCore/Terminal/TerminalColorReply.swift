/// A terminal's answer to a color query, as `peep rex view` reads them from its input (M8, #131):
/// OSC 10 (foreground), OSC 11 (background), OSC 4 (a palette entry), and the color scheme
/// report `CSI ? 997 ; 1 n` (dark) or `; 2 n` (light), which a terminal sends for `CSI ? 996 n`
/// and, with mode 2031 on, whenever its appearance changes.
///
/// Input from the terminal is untrusted: only these exact forms are accepted, colors only as
/// X11 `rgb:` specifications with 1 to 4 hex digits per channel, and anything else is skipped.
public enum TerminalColorReply: Sendable, Equatable {
    case foreground(ThemeColor)
    case background(ThemeColor)
    /// An entry of the 256-color palette (`peep rex view` asks for 0-15).
    case palette(index: Int, color: ThemeColor)
    case colorScheme(isDark: Bool)

    private static let escape: UInt8 = 0x1B
    private static let bell: UInt8 = 0x07
    /// The longest OSC payload worth reading: `4;255;rgb:ffff/ffff/ffff` is 24 bytes.
    private static let maximumPayload = 64

    /// The replies in `bytes`, in order. Other input (keys, mouse reports, other replies, and
    /// malformed or truncated sequences) is skipped.
    public static func replies(in bytes: some Collection<UInt8>) -> [TerminalColorReply] {
        let bytes = Array(bytes)
        var replies: [TerminalColorReply] = []
        var index = 0
        while index < bytes.count {
            guard bytes[index] == escape, index + 1 < bytes.count else {
                index += 1
                continue
            }
            switch bytes[index + 1] {
            case UInt8(ascii: "]"):
                let (payload, next) = oscPayload(bytes, from: index + 2)
                if let payload, let reply = osc(payload) {
                    replies.append(reply)
                }
                index = next
            case UInt8(ascii: "["):
                let (reply, next) = colorSchemeReport(bytes, from: index + 2)
                if let reply {
                    replies.append(reply)
                }
                index = next
            default:
                index += 1
            }
        }
        return replies
    }

    /// The payload of an OSC sequence starting at `start` (after `ESC ]`) and the index after its
    /// terminator (BEL or `ESC \`); a nil payload when it's unterminated or too long.
    private static func oscPayload(_ bytes: [UInt8], from start: Int) -> ([UInt8]?, Int) {
        var index = start
        while index < bytes.count, index - start <= maximumPayload {
            switch bytes[index] {
            case bell:
                return (Array(bytes[start..<index]), index + 1)
            case escape:
                if index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "\\") {
                    return (Array(bytes[start..<index]), index + 2)
                }
                return (nil, index)
            default:
                index += 1
            }
        }
        return (nil, index)
    }

    /// `10;rgb:…`, `11;rgb:…`, or `4;N;rgb:…`.
    private static func osc(_ payload: [UInt8]) -> TerminalColorReply? {
        guard let text = String(bytes: payload, encoding: .ascii) else {
            return nil
        }
        let fields = text.split(separator: ";", omittingEmptySubsequences: false)
        switch fields.first {
        case "10" where fields.count == 2:
            return color(fields[1]).map(TerminalColorReply.foreground)
        case "11" where fields.count == 2:
            return color(fields[1]).map(TerminalColorReply.background)
        case "4" where fields.count == 3:
            guard fields[1].count <= 3, fields[1].allSatisfy(\.isASCIIDigit), let index = Int(fields[1]),
                (0...255).contains(index), let color = color(fields[2])
            else {
                return nil
            }
            return .palette(index: index, color: color)
        default:
            return nil
        }
    }

    /// An X11 `rgb:R/G/B` specification, each channel 1-4 hex digits scaled to 8 bits.
    static func color(_ specification: Substring) -> ThemeColor? {
        guard specification.hasPrefix("rgb:") else {
            return nil
        }
        let channels = specification.dropFirst(4).split(separator: "/", omittingEmptySubsequences: false)
        guard channels.count == 3 else {
            return nil
        }
        var values: [UInt8] = []
        for channel in channels {
            guard (1...4).contains(channel.count), channel.allSatisfy(\.isASCIIHexDigit),
                let value = UInt32(channel, radix: 16)
            else {
                return nil
            }
            let maximum = (UInt32(1) << (4 * UInt32(channel.count))) - 1
            values.append(UInt8((Double(value) * 255 / Double(maximum)).rounded()))
        }
        return ThemeColor(red: values[0], green: values[1], blue: values[2])
    }

    /// `? 997 ; 1 n` or `? 997 ; 2 n` after `ESC [`; otherwise nil and the index to resume at
    /// (just past the `ESC [`, so a key sequence there is skipped by the main loop).
    private static func colorSchemeReport(_ bytes: [UInt8], from start: Int) -> (TerminalColorReply?, Int) {
        let dark = Array("?997;1n".utf8)
        let light = Array("?997;2n".utf8)
        for (pattern, isDark) in [(dark, true), (light, false)]
        where bytes.count - start >= pattern.count && Array(bytes[start..<start + pattern.count]) == pattern {
            return (.colorScheme(isDark: isDark), start + pattern.count)
        }
        return (nil, start)
    }
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
    fileprivate var isASCIIHexDigit: Bool { isASCII && isHexDigit }
}
