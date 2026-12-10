import Foundation

/// Writes messages as frames.
public enum PaneFrame {
    /// `message` as a frame: its JSON's length (4 bytes, big-endian), then the JSON.
    public static func encode(_ message: PaneMessage) throws -> Data {
        try message.validate()
        let json = try JSONEncoder().encode(message)
        guard json.count <= PaneLimits.maximumFrame else {
            throw PaneProtocolError("Message is too large.")
        }
        var frame = Data()
        withUnsafeBytes(of: UInt32(json.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(json)
        return frame
    }
}

/// Reads frames from a byte stream in whatever pieces they arrive.
public struct PaneFrameReader: Sendable {
    private var buffer = Data()

    public init() {}

    /// Adds `bytes` and returns the complete messages they finish. Throws on a frame over
    /// `PaneLimits.maximumFrame` (before buffering it), undecodable JSON, or a message that
    /// fails `validate()`; the connection should be closed then.
    public mutating func read(_ bytes: Data) throws -> [PaneMessage] {
        buffer.append(bytes)
        var messages: [PaneMessage] = []
        while buffer.count >= 4 {
            let length = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length <= PaneLimits.maximumFrame else {
                throw PaneProtocolError("Frame is too large.")
            }
            guard buffer.count >= 4 + length else {
                break
            }
            let start = buffer.startIndex
            let json = buffer.subdata(in: start + 4..<start + 4 + length)
            buffer.removeSubrange(start..<start + 4 + length)
            let message: PaneMessage
            do {
                message = try JSONDecoder().decode(PaneMessage.self, from: json)
            } catch {
                throw PaneProtocolError("Message is not valid.")
            }
            try message.validate()
            messages.append(message)
        }
        return messages
    }
}
