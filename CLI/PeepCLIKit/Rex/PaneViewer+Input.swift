import Foundation
import PeepCore

extension PaneViewer {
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
        if let scroll = Self.scroll(for: key) {
            output.messages.append(.command(.scroll(scroll)))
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
            if let command = Self.command(for: key.name) {
                output.messages.append(.command(command))
            }
        }
    }

    /// The keys that only send a command.
    private static func command(for key: TerminalKey.Name) -> PaneCommand? {
        switch key {
        case .backspace, .character("H"): .back
        case .character("L"): .forward
        case .character("+"), .character("="): .zoomIn
        case .character("-"): .zoomOut
        case .character("0"): .zoomReset
        case .character("o"): .popOut
        case .character("c"), .character("y"): .copy
        default: nil
        }
    }

    /// The scroll a key asks for, if it's a scrolling key.
    static func scroll(for key: TerminalKey) -> PaneScroll? {
        switch key.name {
        case .character("j"), .downArrow, .enter: .lineDown
        case .character("k"), .upArrow: .lineUp
        case .character("d"): .halfPageDown
        case .character("u"): .halfPageUp
        case .character(" ") where key.shift: .pageUp
        case .character("b"), .pageUp: .pageUp
        case .character("f") where key.control: .pageDown
        case .character(" "), .pageDown: .pageDown
        case .character("g"), .home: .top
        case .character("G"), .end: .bottom
        default: nil
        }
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
}
