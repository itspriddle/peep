import CoreGraphics
import Foundation

/// A Rex session's layout, as `rex api call session.view '{"session_id":…}'` prints it (M8):
/// its windows (Rex's tabs), each with a tiled layer and any floating layers, and every block's
/// rectangle as a fraction of its window's layout area. Unknown keys are ignored, so a newer Rex
/// that adds fields still decodes.
public struct RexSessionView: Sendable, Equatable, Decodable {
    public var sessionID: String
    /// The session's label, which Rex's macOS window shows in its title.
    public var label: String
    public var activeWindowID: String?
    public var windows: [Window]

    public struct Window: Sendable, Equatable, Decodable {
        public var id: String
        public var label: String
        public var focusedBlockID: String?
        /// The block zoomed to fill the window, if any; the window's other blocks are hidden.
        public var zoomedBlockID: String?
        public var layers: [Layer]

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
            focusedBlockID = try container.decodeIfPresent(String.self, forKey: .focusedBlockID)
            let zoomed = try container.decodeIfPresent(String.self, forKey: .zoomedBlockID)
            zoomedBlockID = zoomed?.isEmpty == false ? zoomed : nil
            layers = try container.decodeIfPresent([Layer].self, forKey: .layers) ?? []
        }
    }

    public struct Layer: Sendable, Equatable, Decodable {
        /// `tiled` or `floating`; anything else is treated as tiled.
        public var kind: String
        /// `minimized` for a minimized floating layer.
        public var state: String?
        /// Each block's rectangle in the layer's layout tree, by block id.
        public var rects: [String: CGRect]
        /// The blocks the layer lists (some may be missing from the layout tree).
        public var blockIDs: [String]

        public var isFloating: Bool { kind == "floating" }
        public var isMinimized: Bool { state == "minimized" }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "tiled"
            state = try container.decodeIfPresent(String.self, forKey: .state)
            let layout = try container.decodeIfPresent(LayoutNode.self, forKey: .layout)
            rects = Dictionary(layout?.rects ?? [], uniquingKeysWith: { first, _ in first })
            blockIDs = try container.decodeIfPresent([LayerBlock].self, forKey: .blocks)?.map(\.id) ?? []
        }
    }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case label
        case activeWindowID = "active_window_id"
        case windows
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try container.decodeIfPresent(String.self, forKey: .sessionID) ?? ""
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        activeWindowID = try container.decodeIfPresent(String.self, forKey: .activeWindowID)
        windows = try container.decodeIfPresent([Window].self, forKey: .windows) ?? []
    }

    /// Decodes `session.view`'s output.
    public init(json: Data) throws {
        self = try JSONDecoder().decode(RexSessionView.self, from: json)
    }

    /// Every block in the session, in any window or layer: a followed block missing from it was
    /// closed in Rex.
    public var blockIDs: Set<String> {
        var ids = Set<String>()
        for window in windows {
            for layer in window.layers {
                ids.formUnion(layer.blockIDs)
                ids.formUnion(layer.rects.keys)
            }
        }
        return ids
    }

    /// The window holding `block`, in any layer.
    public func window(containing block: String) -> Window? {
        windows.first { $0.contains(block) }
    }

    /// The active window.
    public var activeWindow: Window? {
        windows.first { $0.id == activeWindowID }
    }

    /// The focused block of the active window.
    public var focusedBlockID: String? {
        activeWindow?.focusedBlockID
    }

    /// Where `block` is in its window's layout area, or why it isn't shown.
    public func placement(of block: String) -> RexBlockPlacement {
        guard let window = windows.first(where: { $0.contains(block) }) else {
            return .hidden(.missing)
        }
        guard window.id == activeWindowID else {
            return .hidden(.inactiveWindow)
        }
        if let zoomed = window.zoomedBlockID {
            return zoomed == block ? .shown(CGRect(x: 0, y: 0, width: 1, height: 1), floating: false) : .hidden(.zoomed)
        }
        for layer in window.layers {
            guard let rect = layer.rects[block] else {
                continue
            }
            guard layer.isFloating else {
                return .shown(rect, floating: false)
            }
            return layer.isMinimized ? .hidden(.minimized) : .shown(rect, floating: true)
        }
        return .hidden(.notLaidOut)
    }
}

extension RexSessionView.Window {
    enum CodingKeys: String, CodingKey {
        case id = "window_id"
        case label
        case focusedBlockID = "focused_block_id"
        case zoomedBlockID = "zoomed_block_id"
        case layers
    }

    func contains(_ block: String) -> Bool {
        layers.contains { $0.rects[block] != nil || $0.blockIDs.contains(block) }
    }

    /// Every block in the window, in any layer.
    public var blockIDs: Set<String> {
        layers.reduce(into: Set<String>()) { ids, layer in
            ids.formUnion(layer.blockIDs)
            ids.formUnion(layer.rects.keys)
        }
    }
}

extension RexSessionView.Layer {
    enum CodingKeys: String, CodingKey {
        case kind, state, layout, blocks
    }
}

/// A block a layer lists; only its id matters.
private struct LayerBlock: Decodable {
    var id: String

    enum CodingKeys: String, CodingKey {
        case id = "block_id"
    }
}

/// Where a block is in its Rex window, from `RexSessionView.placement(of:)`.
public enum RexBlockPlacement: Sendable, Equatable {
    /// Shown at `rect`, a fraction of the window's layout area (origin at the top left). A
    /// floating block's rectangle is in the floating area, which `RexChromeInsets` lays out
    /// apart from the tiled one.
    case shown(CGRect, floating: Bool)
    case hidden(HiddenReason)

    public enum HiddenReason: Sendable, Equatable {
        /// No window has the block: it was closed.
        case missing
        /// Its window isn't the session's active one (another Rex tab is showing).
        case inactiveWindow
        /// Another block in its window is zoomed.
        case zoomed
        /// Its floating layer is minimized.
        case minimized
        /// A layer lists it, but no layout tree places it.
        case notLaidOut
    }
}

/// Decodes a layout tree node (`rect` plus `block_id`, or `rect` plus a `split` with `before` and
/// `after`), flattening it to each block's rectangle.
private struct LayoutNode: Decodable {
    var rects: [(String, CGRect)]

    enum CodingKeys: String, CodingKey {
        case rect
        case blockID = "block_id"
        case split
    }

    enum SplitKeys: String, CodingKey {
        case before, after
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rects = []
        if let block = try container.decodeIfPresent(String.self, forKey: .blockID),
            let numbers = try container.decodeIfPresent([Double].self, forKey: .rect), numbers.count == 4
        {
            rects.append((block, CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])))
        }
        if container.contains(.split), try !container.decodeNil(forKey: .split) {
            let split = try container.nestedContainer(keyedBy: SplitKeys.self, forKey: .split)
            for key in [SplitKeys.before, .after] {
                if let child = try split.decodeIfPresent(LayoutNode.self, forKey: key) {
                    rects += child.rects
                }
            }
        }
    }
}
