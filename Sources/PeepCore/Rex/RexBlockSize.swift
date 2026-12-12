import Foundation

/// A block's terminal size, as `rex block call -s SESSION -b BLOCK size` prints it (M8).
public struct RexBlockSize: Sendable, Equatable, Decodable {
    public var columns: Int
    public var rows: Int
    /// A cell's size in device pixels, or 0 when Rex doesn't know it.
    public var cellWidth: Int
    public var cellHeight: Int
    /// Whether any Rex client displays the block (`desired` isn't empty).
    public var isDisplayed: Bool

    public init(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int, isDisplayed: Bool) {
        self.columns = columns
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.isDisplayed = isDisplayed
    }

    enum CodingKeys: String, CodingKey {
        case columns, rows, desired
        case cellWidth = "cell_width_px"
        case cellHeight = "cell_height_px"
    }

    /// One client's size request; only whether there are any matters.
    private struct Desired: Decodable {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        columns = try container.decodeIfPresent(Int.self, forKey: .columns) ?? 0
        rows = try container.decodeIfPresent(Int.self, forKey: .rows) ?? 0
        cellWidth = try container.decodeIfPresent(Int.self, forKey: .cellWidth) ?? 0
        cellHeight = try container.decodeIfPresent(Int.self, forKey: .cellHeight) ?? 0
        isDisplayed = try !(container.decodeIfPresent([Desired].self, forKey: .desired) ?? []).isEmpty
    }

    public init(json: Data) throws {
        self = try JSONDecoder().decode(RexBlockSize.self, from: json)
    }

    /// The size as a pane grid.
    public var grid: PaneGrid {
        PaneGrid(columns: columns, rows: rows, cellWidth: cellWidth, cellHeight: cellHeight)
    }
}

/// A line of `rex events --all --json` (M8): only the session it concerns matters, so the layout
/// tracker refreshes that session's view.
public enum RexEvent {
    /// The session a line is about (`payload.session_id`, as `session_event` lines have), or nil when it
    /// isn't a session event or doesn't parse.
    public static func sessionID(inLine line: Data) -> String? {
        try? JSONDecoder().decode(RexEventLine.self, from: line).payload?.sessionID
    }
}

private struct RexEventLine: Decodable {
    var payload: RexEventPayload?
}

private struct RexEventPayload: Decodable {
    var sessionID: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
    }
}
