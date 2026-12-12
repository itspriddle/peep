import CoreGraphics
import Foundation

/// One of Rex's windows on screen (M8), from the window server's list.
public struct RexWindow: Sendable, Equatable {
    /// The window number (`NSWindow.windowNumber` space).
    public var number: Int
    /// The window's title; empty without Screen Recording permission.
    public var title: String
    /// Core Graphics' coordinates: origin at the top left of the main screen, points.
    public var bounds: CGRect

    public init(number: Int, title: String, bounds: CGRect) {
        self.number = number
        self.title = title
        self.bounds = bounds
    }
}

/// Which Rex window shows which session, learned by watching Rex (M8): Rex records the session
/// the reader last focused (`Workspace.lastFocusedSession`), and while Rex is frontmost its front
/// window shows that session. A pairing is learned only when two samples in a row agree, so a
/// window switch caught between the two writes isn't recorded.
public struct RexWindowPairing: Sendable, Equatable {
    /// Session id by window number.
    public private(set) var sessions: [Int: String] = [:]
    /// The session Rex last focused, as of the last sample.
    public private(set) var focusedSession: String?
    private var candidate: Candidate?

    private struct Candidate: Sendable, Equatable {
        var window: Int
        var session: String
    }

    public init(sessions: [Int: String] = [:], focusedSession: String? = nil) {
        self.sessions = sessions
        self.focusedSession = focusedSession
    }

    /// Takes one sample: `windows` front to back, the session Rex last focused, and whether Rex
    /// is the frontmost app. Pairings for windows no longer on screen are dropped.
    public mutating func learn(windows: [RexWindow], focusedSession: String?, rexIsFrontmost: Bool) {
        self.focusedSession = focusedSession
        let live = Set(windows.map(\.number))
        sessions = sessions.filter { live.contains($0.key) }
        guard rexIsFrontmost, let front = windows.first, let focusedSession else {
            candidate = nil
            return
        }
        let sample = Candidate(window: front.number, session: focusedSession)
        if candidate == sample {
            sessions = sessions.filter { $0.value != focusedSession }
            sessions[front.number] = focusedSession
        }
        candidate = sample
    }

    /// The session id in Rex's `Workspace.lastFocusedSession` preference (JSON with `sessionID`).
    public static func focusedSession(fromPreference data: Data) -> String? {
        struct Preference: Decodable {
            var sessionID: String?
        }
        return try? JSONDecoder().decode(Preference.self, from: data).sessionID
    }
}

/// Picks the Rex window that shows a session (M8). Titles are often empty (they need Screen
/// Recording permission), so they're only the first of several clues.
public enum RexWindowMatching {
    /// A score must beat the runner-up by more than this many points.
    public static let scoreMargin = 2.0

    /// The window for `session` among `windows`, or nil when it can't be told:
    /// 1. a window titled the session's label (or ending in ` - <label>`);
    /// 2. the window `pairing` learned for the session;
    /// 3. for the session Rex last focused only (`pairing.focusedSession`): the one window not paired with another session,
    ///    else the unpaired window whose `mismatch` (how far the pane's grid is from its body
    ///    there, `RexPaneGeometry.mismatch`) beats every other by `scoreMargin`.
    public static func window(
        for session: String, label: String, among windows: [RexWindow], pairing: RexWindowPairing,
        mismatch: (RexWindow) -> Double?
    ) -> RexWindow? {
        if !label.isEmpty,
            let titled = windows.first(where: {
                !$0.title.isEmpty && ($0.title == label || $0.title.hasSuffix(" - \(label)"))
            })
        {
            return titled
        }
        if let paired = windows.first(where: { pairing.sessions[$0.number] == session }) {
            return paired
        }
        guard session == pairing.focusedSession else {
            return nil
        }
        let free = windows.filter { pairing.sessions[$0.number] == nil }
        if free.count == 1 {
            return free.first
        }
        let scored = free.compactMap { window in mismatch(window).map { (window, $0) } }.sorted { $0.1 < $1.1 }
        guard scored.count == free.count, scored.count > 1 else {
            return nil
        }
        return scored[1].1 - scored[0].1 > scoreMargin ? scored[0].0 : nil
    }
}
