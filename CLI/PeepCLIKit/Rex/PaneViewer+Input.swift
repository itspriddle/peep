import Foundation
import PeepCore

extension PaneViewer {
    /// Scroll steps, in cells.
    static let lineStep = 2
    static let wheelStep = 3
    /// How far a press may move and still be a click, in pixels.
    static let clickSlop = 6

    mutating func key(_ key: TerminalKey, now: Double, into output: inout Output) {
        if key.control, key.name == .character("c") {
            output.quit = .normal
            return
        }
        if findInput != nil {
            findKey(key, into: &output)
            return
        }
        guard !key.command else {
            if key.name == .character("f") {
                startFind(into: &output)
            }
            return
        }
        if showsHelp {
            showsHelp = false
            output.terminal += statusLine()
        }
        if scrollKey(key, into: &output) {
            return
        }
        switch key.name {
        case .character("q"):
            output.quit = .normal
        case .character("/"):
            startFind(into: &output)
        case .character("n") where findActive:
            output.messages.append(.command(.findNext))
        case .character("N") where findActive:
            output.messages.append(.command(.findPrevious))
        case .escape where findActive:
            findActive = false
            statusMessage = nil
            output.messages.append(.command(.endFind))
            output.terminal += statusLine()
        case .character("r"):
            statusMessage = nil
            requery(now: now, into: &output)
            output.terminal += statusLine()
        case .character("?"):
            showsHelp = true
            output.terminal += statusLine()
        default:
            if let command = Self.command(for: key.name, top: top) {
                output.messages.append(.command(command))
            }
        }
    }

    /// The keys that only send a command.
    private static func command(for key: TerminalKey.Name, top: Int) -> PaneCommand? {
        switch key {
        case .backspace, .character("H"): .back
        case .character("L"): .forward
        case .character("+"), .character("="): .zoomIn
        case .character("-"): .zoomOut
        case .character("0"): .zoomReset
        case .character("o"): .popOut(top: top)
        default: nil
        }
    }

    /// Scrolling keys; whether `key` was one.
    private mutating func scrollKey(_ key: TerminalKey, into output: inout Output) -> Bool {
        let cell = geometry.cellHeight
        let page = max(geometry.viewportHeight - 2 * cell, cell)
        switch key.name {
        case .character("j"), .downArrow, .enter:
            scroll(to: top + Self.lineStep * cell, into: &output)
        case .character("k"), .upArrow:
            scroll(to: top - Self.lineStep * cell, into: &output)
        case .character("d"):
            scroll(to: top + geometry.viewportHeight / 2, into: &output)
        case .character("u"):
            scroll(to: top - geometry.viewportHeight / 2, into: &output)
        case .character(" ") where key.shift, .character("b"), .pageUp:
            scroll(to: top - page, into: &output)
        case .character(" "),
            .character("f") where key.control, .pageDown:
            scroll(to: top + page, into: &output)
        case .character("g"), .home:
            scroll(to: 0, into: &output)
        case .character("G"), .end:
            scroll(to: Int.max / 2, into: &output)
        default:
            return false
        }
        return true
    }

    private mutating func startFind(into output: inout Output) {
        findInput = ""
        output.terminal += statusLine()
    }

    /// Typing a find query in the status line.
    private mutating func findKey(_ key: TerminalKey, into output: inout Output) {
        guard var query = findInput else {
            return
        }
        switch key.name {
        case .escape:
            findInput = nil
        case .enter:
            findInput = nil
            if !query.isEmpty {
                findActive = true
                output.messages.append(.command(.find(String(query.prefix(PaneLimits.maximumFindQuery / 4)))))
            }
        case .backspace:
            if query.isEmpty {
                findInput = nil
            } else {
                query.removeLast()
                findInput = query
            }
        case .character(let character) where !key.control && !key.command:
            query.append(character)
            findInput = query
        default:
            break
        }
        output.terminal += statusLine()
    }

    mutating func mouse(_ mouse: TerminalMouse, into output: inout Output) {
        let cell = geometry.cellHeight
        switch mouse.kind {
        case .wheelDown:
            scroll(to: top + Self.wheelStep * cell, into: &output)
        case .wheelUp:
            scroll(to: top - Self.wheelStep * cell, into: &output)
        case .press(button: 0):
            press = (mouse.left, mouse.top)
        case .release(button: 0):
            defer { press = nil }
            guard let press, abs(press.left - mouse.left) <= Self.clickSlop,
                abs(press.top - mouse.top) <= Self.clickSlop, mouse.top < geometry.viewportHeight,
                let document
            else {
                return
            }
            output.messages.append(
                .click(PanePoint(generation: document.generation, left: mouse.left, top: top + mouse.top)))
        case .move:
            let url = mouse.top < geometry.viewportHeight ? link(atLeft: mouse.left, top: top + mouse.top)?.url : nil
            if url != hoveredURL {
                hoveredURL = url
                output.terminal += TerminalModes.pointer(url == nil ? "default" : "pointer") + statusLine()
            }
        default:
            break
        }
    }

    /// The link under a page point, from the tiles' link boxes.
    func link(atLeft left: Int, top pageTop: Int) -> PaneLink? {
        let index = pageTop / PaneConversation.tileHeight
        return tiles[index]?.links.first { link in
            (link.left..<link.left + link.width).contains(left) && (link.top..<link.top + link.height).contains(pageTop)
        }
    }
}
