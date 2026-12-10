import Foundation
import PeepCore

/// What `peep rex view` reads from its terminal (#133): keys, mouse reports, and the terminal's
/// replies to its queries. Everything is untrusted input; `TerminalInputParser` turns bytes into
/// these and drops what it doesn't recognize.
enum TerminalEvent: Equatable, Sendable {
    case key(TerminalKey)
    case mouse(TerminalMouse)
    /// Mode 2048's in-band resize report: cells and pixels of the text area.
    case resize(rows: Int, columns: Int, pixelHeight: Int, pixelWidth: Int)
    /// `CSI 16 t`'s answer: one cell's size in pixels.
    case cellSize(height: Int, width: Int)
    case color(TerminalColorReply)
    /// A kitty graphics reply (`ESC _ G … ; message ESC \`): the image id and the message (`OK`
    /// or an error such as `ENOENT:…`).
    case graphics(imageID: UInt32?, message: String)
    /// Primary device attributes (`CSI ? … c`), which `peep rex view` sends last in a batch of
    /// queries: every reply before it has arrived.
    case deviceAttributes
}

/// A key press, with its modifiers.
struct TerminalKey: Equatable, Sendable {
    enum Name: Equatable, Sendable {
        case character(Character)
        case enter, tab, backspace, escape
        case upArrow, downArrow, leftArrow, rightArrow, home, end, pageUp, pageDown
    }

    var name: Name
    var shift = false
    var control = false
    var option = false
    var command = false

    init(_ name: Name, shift: Bool = false, control: Bool = false, option: Bool = false, command: Bool = false) {
        self.name = name
        self.shift = shift
        self.control = control
        self.option = option
        self.command = command
    }
}

/// An SGR mouse report (mode 1006), in pixels with mode 1016: zero-based from the pane's top
/// left.
struct TerminalMouse: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case press(button: Int)
        case release(button: Int)
        /// Motion with no button (mode 1003) or a drag.
        case move
        case wheelUp, wheelDown, wheelLeft, wheelRight
    }

    var kind: Kind
    var left: Int
    var top: Int
    var shift = false
}

/// Turns terminal input into `TerminalEvent`s, in whatever pieces it arrives.
struct TerminalInputParser {
    private static let escape: UInt8 = 0x1B
    /// The longest sequence kept while waiting for the rest; longer ones are dropped.
    private static let maximumSequence = 4096

    private var buffer: [UInt8] = []

    /// Adds `bytes` and returns the events they complete. A lone trailing `ESC` (or an
    /// unfinished sequence) waits for more input or `flush()`.
    mutating func read(_ bytes: some Sequence<UInt8>) -> [TerminalEvent] {
        buffer.append(contentsOf: bytes)
        var events: [TerminalEvent] = []
        var index = 0
        while index < buffer.count {
            guard let (event, length) = parse(at: index) else {
                break
            }
            if let event {
                events.append(event)
            }
            index += length
        }
        buffer.removeFirst(index)
        if buffer.count > Self.maximumSequence {
            buffer.removeAll()
        }
        return events
    }

    /// Called when no input followed a pending `ESC` for a while: it was the Escape key. Any
    /// other unfinished sequence is dropped.
    mutating func flush() -> [TerminalEvent] {
        defer { buffer.removeAll() }
        return buffer == [Self.escape] ? [.key(TerminalKey(.escape))] : []
    }

    /// Whether input is waiting for more (the caller flushes after a short timeout).
    var isPending: Bool { !buffer.isEmpty }

    /// The event at `index` and the bytes it used (a nil event for bytes skipped), or nil when
    /// the sequence there isn't complete yet.
    private func parse(at index: Int) -> (TerminalEvent?, Int)? {
        let byte = buffer[index]
        guard byte == Self.escape else {
            return plain(at: index)
        }
        guard index + 1 < buffer.count else {
            return nil
        }
        switch buffer[index + 1] {
        case UInt8(ascii: "["):
            return csi(at: index)
        case UInt8(ascii: "]"):
            return stringSequence(at: index) { payload in
                TerminalColorReply.replies(in: [Self.escape, UInt8(ascii: "]")] + payload + [0x07]).first.map {
                    TerminalEvent.color($0)
                }
            }
        case UInt8(ascii: "_"):
            return stringSequence(at: index, parse: Self.graphicsReply)
        case UInt8(ascii: "P"):
            return stringSequence(at: index) { _ in nil }
        case UInt8(ascii: "O"):
            // SS3 arrows and Home/End (application cursor mode).
            guard index + 2 < buffer.count else {
                return nil
            }
            return (Self.ss3(buffer[index + 2]).map { .key(TerminalKey($0)) }, 3)
        case Self.escape:
            return (.key(TerminalKey(.escape)), 1)
        default:
            // Option + key, as ESC then the key.
            guard let (event, length) = plain(at: index + 1) else {
                return nil
            }
            if case .key(var key) = event {
                key.option = true
                return (.key(key), length + 1)
            }
            return (event, length + 1)
        }
    }

    /// A byte that isn't an escape: a control key or a UTF-8 character.
    private func plain(at index: Int) -> (TerminalEvent?, Int)? {
        let byte = buffer[index]
        switch byte {
        case 0x0D, 0x0A: return (.key(TerminalKey(.enter)), 1)
        case 0x09: return (.key(TerminalKey(.tab)), 1)
        case 0x7F, 0x08: return (.key(TerminalKey(.backspace)), 1)
        case 0x01...0x1A:
            let letter = Character(UnicodeScalar(byte + 0x60))
            return (.key(TerminalKey(.character(letter), control: true)), 1)
        case 0x00..<0x20: return (nil, 1)
        default:
            let length = byte < 0x80 ? 1 : byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            guard index + length <= buffer.count else {
                return nil
            }
            guard let text = String(bytes: buffer[index..<index + length], encoding: .utf8), let character = text.first
            else {
                return (nil, 1)
            }
            return (.key(TerminalKey(.character(character))), length)
        }
    }

    /// `ESC [` parameters, intermediates, final byte.
    private func csi(at index: Int) -> (TerminalEvent?, Int)? {
        var end = index + 2
        while end < buffer.count, !(0x40...0x7E).contains(buffer[end]) {
            guard (0x20...0x3F).contains(buffer[end]) else {
                return (nil, end - index)  // Not a CSI after all: skip what was read.
            }
            end += 1
        }
        guard end < buffer.count else {
            return nil
        }
        let body = String(bytes: buffer[index + 2..<end], encoding: .utf8) ?? ""
        let final = Character(UnicodeScalar(buffer[end]))
        let length = end - index + 1
        return (Self.csiEvent(body: body, final: final, raw: Array(buffer[index...end])), length)
    }

    /// An `OSC`, `APC`, or `DCS` string ending in `ST` (or BEL); `parse` gets its payload.
    private func stringSequence(at index: Int, parse: ([UInt8]) -> TerminalEvent?) -> (TerminalEvent?, Int)? {
        var end = index + 2
        while end < buffer.count {
            if buffer[end] == 0x07 {
                return (parse(Array(buffer[index + 2..<end])), end - index + 1)
            }
            if buffer[end] == Self.escape {
                guard end + 1 < buffer.count else {
                    return nil
                }
                let length = buffer[end + 1] == UInt8(ascii: "\\") ? end - index + 2 : end - index
                return (buffer[end + 1] == UInt8(ascii: "\\") ? parse(Array(buffer[index + 2..<end])) : nil, length)
            }
            end += 1
        }
        return nil
    }

    private static func ss3(_ byte: UInt8) -> TerminalKey.Name? {
        switch byte {
        case UInt8(ascii: "A"): .upArrow
        case UInt8(ascii: "B"): .downArrow
        case UInt8(ascii: "C"): .rightArrow
        case UInt8(ascii: "D"): .leftArrow
        case UInt8(ascii: "H"): .home
        case UInt8(ascii: "F"): .end
        default: nil
        }
    }

    /// `G<key=value,…>;<message>` from the terminal's graphics replies.
    private static func graphicsReply(_ payload: [UInt8]) -> TerminalEvent? {
        guard payload.first == UInt8(ascii: "G"), let text = String(bytes: payload.dropFirst(), encoding: .utf8)
        else {
            return nil
        }
        let parts = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        var imageID: UInt32?
        for field in parts[0].split(separator: ",") {
            let pair = field.split(separator: "=", maxSplits: 1)
            if pair.count == 2, pair[0] == "i" {
                imageID = UInt32(pair[1])
            }
        }
        let message = parts.count > 1 ? String(parts[1].prefix(200)) : ""
        return .graphics(imageID: imageID, message: message)
    }

    private static func csiEvent(body: String, final: Character, raw: [UInt8]) -> TerminalEvent? {
        if body.hasPrefix("<"), final == "M" || final == "m" {
            return mouse(body.dropFirst(), released: final == "m")
        }
        if body.hasPrefix("?"), final == "c" {
            return .deviceAttributes
        }
        if body.hasPrefix("?997;"), final == "n" {
            return TerminalColorReply.replies(in: raw).first.map(TerminalEvent.color)
        }
        let fields = body.split(separator: ";", omittingEmptySubsequences: false).map { field in
            field.split(separator: ":").first.flatMap { Int($0) }
        }
        switch final {
        case "t":
            if fields.count == 5, fields[0] == 48, let rows = fields[1], let columns = fields[2],
                let height = fields[3], let width = fields[4]
            {
                return .resize(rows: rows, columns: columns, pixelHeight: height, pixelWidth: width)
            }
            if fields.count == 3, fields[0] == 6, let height = fields[1], let width = fields[2] {
                return .cellSize(height: height, width: width)
            }
            return nil
        case "u":
            return kittyKey(fields)
        case "A", "B", "C", "D", "H", "F":
            guard let name = ss3(UInt8(ascii: final.unicodeScalars.first ?? "A")) else {
                return nil
            }
            return .key(modified(TerminalKey(name), fields.count > 1 ? fields[1] : nil))
        case "~":
            let name: TerminalKey.Name? =
                switch fields.first.flatMap(\.self) {
                case 1, 7: .home
                case 4, 8: .end
                case 5: .pageUp
                case 6: .pageDown
                default: nil
                }
            return name.map { .key(modified(TerminalKey($0), fields.count > 1 ? fields[1] : nil)) }
        default:
            return nil
        }
    }

    /// Kitty's `CSI code ; modifiers u`.
    private static func kittyKey(_ fields: [Int?]) -> TerminalEvent? {
        guard let code = fields.first.flatMap(\.self) else {
            return nil
        }
        let modifiers = fields.count > 1 ? fields[1] : nil
        let name: TerminalKey.Name
        switch code {
        case 13, 57414: name = .enter
        case 9: name = .tab
        case 127, 8: name = .backspace
        case 27: name = .escape
        default:
            guard let scalar = UnicodeScalar(UInt32(code)), code >= 0x20, !(57344...63743).contains(code) else {
                return nil
            }
            name = .character(Character(scalar))
        }
        return .key(modified(TerminalKey(name), modifiers))
    }

    /// Applies xterm/kitty modifiers (1 + a bit mask: shift 1, option 2, control 4, command 8).
    private static func modified(_ key: TerminalKey, _ modifiers: Int?) -> TerminalKey {
        guard let modifiers, modifiers > 1 else {
            return key
        }
        let bits = modifiers - 1
        var key = key
        key.shift = bits & 1 != 0
        key.option = bits & 2 != 0
        key.control = bits & 4 != 0
        key.command = bits & 8 != 0
        return key
    }

    /// SGR `<button;x;y` (pressed: `M`, released: `m`), x and y one-based.
    private static func mouse(_ body: Substring, released: Bool) -> TerminalEvent? {
        let fields = body.split(separator: ";").map { Int($0) }
        guard fields.count == 3, let code = fields[0], let column = fields[1], let row = fields[2], code >= 0 else {
            return nil
        }
        let left = max(column - 1, 0)
        let top = max(row - 1, 0)
        let shift = code & 4 != 0
        let kind: TerminalMouse.Kind
        if code & 64 != 0 {
            switch code & 3 {
            case 0: kind = .wheelUp
            case 1: kind = .wheelDown
            case 2: kind = .wheelLeft
            default: kind = .wheelRight
            }
        } else if code & 32 != 0 {
            kind = .move
        } else {
            let button = code & 3
            kind = released ? .release(button: button) : .press(button: button)
        }
        return .mouse(TerminalMouse(kind: kind, left: left, top: top, shift: shift))
    }
}
