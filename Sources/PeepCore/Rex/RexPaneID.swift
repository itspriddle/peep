import Foundation

/// A Rex pane: its block and the session the block is in, as Rex names them (`block:<uuid>`,
/// `session:<uuid>`; `PaneMessage.validate()` checks the form). M8.
public struct RexPaneID: Sendable, Hashable, Codable, CustomStringConvertible {
    public var block: String
    public var session: String

    public init(block: String, session: String) {
        self.block = block
        self.session = session
    }

    public var description: String { block }
}
