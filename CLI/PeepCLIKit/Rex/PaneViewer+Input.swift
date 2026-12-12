import Foundation
import PeepCore

extension PaneViewer {
    /// A key: Ctrl-C quits from anywhere; while a query is typed, the key edits it; else it's a
    /// command for the app, or the viewer's own (`?`, `r`, `q`). Any key dismisses help and a
    /// status message. Before `open` is sent, only quitting works (the app hears nothing first).
    mutating func key(_ key: TerminalKey, now: Double, into output: inout Output) {
        if key.control, !key.command, key.name == .character("c") {
            output.quit = .normal
            return
        }
        if findInput != nil {
            findKey(key, into: &output)
            return
        }
        if dismiss(for: key, into: &output) {
            return
        }
        if key.command {
            if key.name == .character("f"), phase != .querying {
                startFind(into: &output)
            }
            return
        }
        if key.name == .character("q"), !key.control, !key.option {
            output.quit = .normal
            return
        }
        guard phase != .querying, !key.option else {
            return
        }
        if let scroll = Self.scroll(for: key) {
            output.messages.append(.command(.scroll(scroll)))
            return
        }
        switch key.name {
        case .character("/"):
            startFind(into: &output)
        case .character("n") where findActive:
            output.messages.append(.command(.findNext))
        case .character("N") where findActive:
            output.messages.append(.command(.findPrevious))
        case .escape where findActive:
            findActive = false
            output.messages.append(.command(.endFind))
        case .character("r") where !key.control:
            requery(now: now, into: &output)
        case .character("?"):
            showsHelp = true
            output.terminal += statusLine()
        default:
            if !key.control, let command = Self.command(for: key.name) {
                output.messages.append(.command(command))
            }
        }
    }

    /// Takes down help or a status message, if either is up; whether that used up the key (Esc
    /// and `?` only dismiss help). A find's result stays for n and N, which replace it.
    private mutating func dismiss(for key: TerminalKey, into output: inout Output) -> Bool {
        if showsHelp {
            showsHelp = false
            output.terminal += statusLine()
            return key.name == .escape || key.name == .character("?")
        }
        let stepsFind = findActive && (key.name == .character("n") || key.name == .character("N"))
        if statusMessage != nil, !stepsFind {
            statusMessage = nil
            output.terminal += statusLine()
        }
        return false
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

    /// The scroll a key asks for, if it's a scrolling key: less's and vim's keys.
    static func scroll(for key: TerminalKey) -> PaneScroll? {
        if key.control {
            switch key.name {
            case .character("e"), .character("n"): return .lineDown
            case .character("y"), .character("p"): return .lineUp
            case .character("d"): return .halfPageDown
            case .character("u"): return .halfPageUp
            case .character("f"): return .pageDown
            case .character("b"): return .pageUp
            case .character: return nil
            default: break
            }
        }
        switch key.name {
        case .character("j"), .downArrow, .enter: return .lineDown
        case .character("k"), .upArrow: return .lineUp
        case .character("d"): return .halfPageDown
        case .character("u"): return .halfPageUp
        case .character(" ") where key.shift: return .pageUp
        case .character("b"), .pageUp: return .pageUp
        case .character(" "), .pageDown: return .pageDown
        case .character("g"), .home: return .top
        case .character("G"), .end: return .bottom
        default: return nil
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
                output.messages.append(.command(.find(query)))
            }
        case .backspace:
            if query.isEmpty {
                findInput = nil
            } else {
                query.removeLast()
                findInput = query
            }
        case .character(let character) where !key.control && !key.command:
            // The protocol's bound, in UTF-8 bytes: typing past it does nothing.
            if query.utf8.count + character.utf8.count <= PaneLimits.maximumFindQuery {
                query.append(character)
                findInput = query
            }
        default:
            break
        }
        output.terminal += statusLine()
    }
}
