import AppKit
import PeepCore

/// Find in a pane (M8, #132): the status line shows "N of M".
extension PaneSession {
    // MARK: Find

    func search(_ query: String) async {
        guard let renderer, renderer.coordinator.hasLoadedPage else {
            return
        }
        guard !query.isEmpty else {
            await endFind()
            return
        }
        try? await renderer.scroll(toPixel: reportedTop)
        await repeatFind(query)
        await sendDocument(after: .keep)
        sendFindStatus()
    }

    /// Searches the page for `query` from the view's top and selects the first match, leaving
    /// the view at it.
    func repeatFind(_ query: String) async {
        guard let coordinator = renderer?.coordinator,
            let matches = try? await coordinator.findMatches(of: query, caseSensitive: false, fromCurrent: true)
        else {
            find = nil
            return
        }
        find = PaneFindState(
            query: query, matchCount: matches.count, index: matches.first, isLimited: matches.isLimited)
        if !matches.isEmpty {
            try? await coordinator.selectMatch(at: matches.first, reveal: true)
        }
    }

    func moveFind(by offset: Int) async {
        guard let renderer, let current = find, !current.isEmpty else {
            return
        }
        let index = (current.index + offset + current.matchCount) % current.matchCount
        find?.index = index
        try? await renderer.scroll(toPixel: reportedTop)
        try? await renderer.coordinator.selectMatch(at: index, reveal: true)
        await sendDocument(after: .keep)
        sendFindStatus()
    }

    func endFind() async {
        guard let renderer, find != nil else {
            return
        }
        find = nil
        try? await renderer.coordinator.clearMatches(selectingCurrent: false)
        send(.status(nil))
        try? await renderer.scroll(toPixel: reportedTop)
        await sendDocument(after: .keep)
    }

    func sendFindStatus() {
        guard let find else {
            return
        }
        guard !find.isEmpty else {
            send(.status("No matches for “\(Self.clipped(find.query))”"))
            return
        }
        send(.status("\(find.index + 1) of \(find.matchCount)\(find.isLimited ? "+" : "")"))
    }
}

/// A pane's search: the query, how many matches, which is selected.
struct PaneFindState {
    var query: String
    /// How many matches (not `count`: SwiftLint's `empty_count` fix would turn `isEmpty`'s
    /// `count == 0` into a call to itself).
    var matchCount: Int
    var index: Int
    var isLimited: Bool

    /// Whether nothing matched.
    var isEmpty: Bool { matchCount == 0 }
}
