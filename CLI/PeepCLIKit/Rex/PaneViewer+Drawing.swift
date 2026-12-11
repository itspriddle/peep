import Foundation
import PeepCore

extension PaneViewer {
    func clamped(_ value: Int) -> Int {
        let bottom = max((document?.pixelHeight ?? 0) - geometry.viewportHeight, 0)
        return min(max(value, 0), bottom)
    }

    /// Scrolls to `value` (page pixels) and redraws.
    mutating func scroll(to value: Int, into output: inout Output) {
        let new = clamped(value)
        guard new != top else {
            return
        }
        top = new
        hoveredURL = nil
        output.terminal += redraw(forced: false)
        output.messages += requests()
    }

    /// Tile indexes overlapping the viewport.
    var visibleTiles: ClosedRange<Int>? {
        guard let document, document.pixelHeight > 0 else {
            return nil
        }
        let bottom = min(top + geometry.viewportHeight, document.pixelHeight) - 1
        guard bottom >= top else {
            return nil
        }
        return (top / PaneConversation.tileHeight)...(bottom / PaneConversation.tileHeight)
    }

    /// `requestTiles` for the visible tiles and their neighbors that aren't current.
    mutating func requests() -> [PaneMessage] {
        guard let document, let visible = visibleTiles else {
            return []
        }
        let last = (document.pixelHeight - 1) / PaneConversation.tileHeight
        let wanted =
            max(visible.lowerBound - Self.prefetchedTiles, 0)...min(visible.upperBound + Self.prefetchedTiles, last)
        // Visible ones first.
        let order = Array(visible) + wanted.filter { !visible.contains($0) }
        var messages: [PaneMessage] = []
        for index in order where tiles[index]?.generation != document.generation && !requested.contains(index) {
            requested.insert(index)
            let tileTop = index * PaneConversation.tileHeight
            let bottom = min(tileTop + PaneConversation.tileHeight, document.pixelHeight)
            messages.append(
                .requestTiles(PaneTileRequest(generation: document.generation, top: tileTop, bottom: bottom)))
        }
        return messages
    }

    /// Places the visible tiles, hides the rest, drops far ones, and draws the status line, in
    /// one synchronized update. `forced` places every visible tile again.
    mutating func redraw(forced: Bool) -> String {
        var text = ""
        let visible = visibleTiles
        let viewportBottom = top + geometry.viewportHeight
        for index in tiles.keys.sorted() {
            guard var tile = tiles[index] else { continue }
            let tileTop = index * PaneConversation.tileHeight
            if let visible, visible.contains(index) {
                let start = max(top, tileTop)
                let end = min(viewportBottom, tileTop + tile.height)
                guard end > start else {
                    if tile.placement != nil {
                        text += KittyGraphics.hide(imageID: tile.imageID)
                        tile.placement = nil
                    }
                    tiles[index] = tile
                    continue
                }
                let screen = start - top
                let row = screen / geometry.cellHeight
                let offset = screen % geometry.cellHeight
                let placement = [start - tileTop, end - start, row, offset]
                if forced || tile.placement != placement {
                    let width = min(geometry.pixelWidth, document?.pixelWidth ?? geometry.pixelWidth)
                    text += "\u{1B}[\(row + 1);1H"
                    text += KittyGraphics.place(
                        imageID: tile.imageID, width: width, sourceTop: placement[0], sourceHeight: placement[1],
                        pixelOffset: offset)
                    tile.placement = placement
                }
                tiles[index] = tile
            } else {
                let isFar = visible.map { abs(index - ($0.lowerBound + $0.upperBound) / 2) > Self.keptTiles } ?? true
                if isFar {
                    text += KittyGraphics.delete(imageID: tile.imageID)
                    tiles[index] = nil
                } else if tile.placement != nil {
                    text += KittyGraphics.hide(imageID: tile.imageID)
                    tile.placement = nil
                    tiles[index] = tile
                }
            }
        }
        return TerminalModes.beginUpdate + text + statusLine() + TerminalModes.endUpdate
    }

    /// The last row: find input, help, a status message, the hovered link, or the title and
    /// position, in reverse video, cut to the pane's width.
    func statusLine(_ override: String? = nil) -> String {
        let text: String
        if let override {
            text = override
        } else if let findInput {
            text = "/" + findInput
        } else if showsHelp {
            text = Self.help
        } else if let hoveredURL {
            text = hoveredURL
        } else if let statusMessage {
            text = statusMessage
        } else {
            text = titleLine
        }
        let line = String(TerminalText.printable(text).prefix(geometry.columns))
        let padding = String(repeating: " ", count: max(geometry.columns - line.count, 0))
        return "\u{1B}[\(geometry.rows);1H\u{1B}[0;7m\(line)\(padding)\u{1B}[0m"
    }

    var titleLine: String {
        guard let document else {
            return "Opening…"
        }
        let bottom = max(document.pixelHeight - geometry.viewportHeight, 0)
        let position = bottom == 0 ? "All" : top == 0 ? "Top" : top >= bottom ? "Bot" : "\(top * 100 / bottom)%"
        let title = document.title.isEmpty ? URL(filePath: document.file).lastPathComponent : document.title
        let room = max(geometry.columns - position.count - 2, 0)
        let shown = String(TerminalText.printable(title).prefix(room))
        return " " + shown + String(repeating: " ", count: max(room - shown.count, 0)) + position + " "
    }

    static let help =
        "j/k scroll  d/u half page  space/b page  g/G top/end  / find  n/N next  "
        + "H/L back/forward  +/-/0 zoom  o open in Peep  r colors  q quit"

    /// A tile arrived: transmit it, replacing the stale one at its place, and redraw. A stale
    /// tile's memory is unlinked instead.
    mutating func show(_ tile: PaneTile, into output: inout Output) {
        guard let document, tile.generation == document.generation,
            tile.top % PaneConversation.tileHeight == 0
        else {
            output.unlink.append(tile.sharedMemoryName)
            return
        }
        let index = tile.top / PaneConversation.tileHeight
        requested.remove(index)
        let imageID = nextImageID
        nextImageID = nextImageID == UInt32.max ? 1 << 24 : nextImageID + 1
        output.terminal += KittyGraphics.transmit(
            imageID: imageID, width: tile.width, height: tile.height, sharedMemoryName: tile.sharedMemoryName)
        if let old = tiles[index] {
            output.terminal += KittyGraphics.delete(imageID: old.imageID)
        }
        tiles[index] = Tile(
            imageID: imageID, generation: tile.generation, height: tile.height, links: tile.links, placement: nil)
        output.terminal += redraw(forced: false)
    }

    /// After scrolling, tell the app the new top once it settles (`scrollReportDelay`).
    mutating func scheduleScrollReport(now: Double) {
        if document != nil, top != reportedTop, deadlines.scroll == nil {
            deadlines.scroll = now + Self.scrollReportDelay
        }
    }

    /// Sends `scrolled` when the view isn't where the app last placed it.
    mutating func reportScroll(into output: inout Output) {
        deadlines.scroll = nil
        if top != reportedTop, document != nil {
            reportedTop = top
            output.messages.append(.command(.scrolled(top: top)))
        }
    }

    /// A graphics reply. The terminal drops images nothing shows when it runs short of room
    /// (Rex: the oldest unplaced ones, past about 150 MB); placing one then fails with ENOENT,
    /// so a tile of ours that is gone is asked for again, quietly. Other errors show.
    mutating func graphicsReply(imageID: UInt32?, message: String, into output: inout Output) {
        guard message != "OK" else {
            return
        }
        if message.hasPrefix("ENOENT"), let imageID,
            let index = tiles.first(where: { $0.value.imageID == imageID })?.key
        {
            tiles[index] = nil
            output.messages += requests()
            return
        }
        statusMessage = "Graphics error: \(message)"
        output.terminal += statusLine()
    }
}
