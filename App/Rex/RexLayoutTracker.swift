import AppKit
import PeepCore

/// Follows Rex panes on screen (M8). Rex can't host Peep's view, so the tracker works out where
/// each pane's body is: `session.view` (the layout, refreshed on `rex events` and once a second)
/// and `block call size` (whether a client shows the block, its grid) come from `rex` off the
/// main actor; Rex's windows and preferences are sampled at display rate (preferences and window
/// learning at 5 Hz). Nothing runs until the first pane is followed, and everything stops with
/// the last.
///
/// A pane is hidden while its block isn't displayed, isn't in its session's active window, is
/// behind a zoomed block or in a minimized floating layer, was closed, its Rex window can't be
/// found, its body is too small, or `rex` can't be run or doesn't answer: each with a
/// `PaneHiddenReason`. It's hidden with no reason for `settleDelay` after its layout changes (Rex
/// animates) and until `rex` first answers.
@MainActor
final class RexLayoutTracker: PanePlacing {
    static let settleDelay: TimeInterval = 0.4
    static let preferencesInterval: TimeInterval = 0.2
    static let refreshInterval: TimeInterval = 1
    static let tickInterval: TimeInterval = 1.0 / 60

    private let environment: RexLayoutEnvironment
    private var followers: [RexPaneID: Follower] = [:]
    private var views: [String: RexSessionView] = [:]
    private var sizes: [RexPaneID: RexBlockSize] = [:]
    private var refreshes: [String: Task<Void, Never>] = [:]
    private var staleSessions = Set<String>()
    /// Why a session has no view: its last refresh failed and none came in before.
    private var failures: [String: PaneHiddenReason] = [:]
    private var pairing = RexWindowPairing()
    private var preferences = RexPreferences(insets: .standard)
    private var lastPreferencesRead = -TimeInterval.infinity
    private var lastRefresh = -TimeInterval.infinity
    private var eventsTask: Task<Void, Never>?
    private var timer: Timer?

    private struct Follower {
        var grid: PaneGrid
        var onChange: @MainActor (PanePlacementState) -> Void
        var state = PanePlacementState.hidden(nil)
        var layout: LayoutKey?
        var settledAt = -TimeInterval.infinity
        /// The window laid over the pane, once the session says.
        var overlayWindow: Int?
    }

    /// What, changed, means Rex is moving the pane: wait for it to settle.
    private struct LayoutKey: Equatable {
        var rect: CGRect
        var floating: Bool
        var insets: RexChromeInsets
        var window: Int
    }

    init(environment: RexLayoutEnvironment) {
        self.environment = environment
    }

    /// Whether the tracker's machinery (events, timer) is running: only while panes are followed.
    var isRunning: Bool { eventsTask != nil }

    // MARK: PanePlacing

    func follow(_ pane: RexPaneID, grid: PaneGrid, onChange: @escaping @MainActor (PanePlacementState) -> Void) {
        if followers.isEmpty {
            start()
        }
        followers[pane] = Follower(grid: grid, onChange: onChange)
        refresh(pane.session)
    }

    func update(_ pane: RexPaneID, grid: PaneGrid) {
        followers[pane]?.grid = grid
    }

    func setOverlayWindow(_ number: Int, for pane: RexPaneID) {
        followers[pane]?.overlayWindow = number
    }

    func stopFollowing(_ pane: RexPaneID) {
        guard followers.removeValue(forKey: pane) != nil else {
            return
        }
        sizes[pane] = nil
        if !followers.keys.contains(where: { $0.session == pane.session }) {
            views[pane.session] = nil
            failures[pane.session] = nil
        }
        if followers.isEmpty {
            stop()
        }
    }

    // MARK: Machinery

    private func start() {
        lastPreferencesRead = -.infinity
        lastRefresh = environment.now()
        let runner = environment.runner
        let delay = environment.eventsRestartDelay
        eventsTask = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                for await line in runner.events() {
                    self?.received(line)
                }
                try? await Task.sleep(for: delay)
            }
        }
        if environment.schedulesTimer {
            let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func stop() {
        eventsTask?.cancel()
        eventsTask = nil
        timer?.invalidate()
        timer = nil
        views = [:]
        sizes = [:]
        failures = [:]
        pairing = RexWindowPairing()
    }

    private func received(_ line: Data) {
        guard let session = RexEvent.sessionID(inLine: line), followers.keys.contains(where: { $0.session == session })
        else {
            return
        }
        refresh(session)
    }

    /// Refreshes every followed session's view and sizes; returns when they're in.
    func refreshAll() async {
        let tasks = Set(followers.keys.map(\.session)).map { refresh($0) }
        for task in tasks {
            await task.value
        }
    }

    /// Fetches `session`'s view and its followed blocks' sizes off the main actor. A refresh asked
    /// for while one runs makes it go again when it's done, rather than running alongside it.
    @discardableResult
    func refresh(_ session: String) -> Task<Void, Never> {
        if let running = refreshes[session] {
            staleSessions.insert(session)
            return running
        }
        let task = Task { [weak self] in
            guard let self else {
                return
            }
            await runRefresh(session)
        }
        refreshes[session] = task
        return task
    }

    private func runRefresh(_ session: String) async {
        repeat {
            let blocks = followers.keys.filter { $0.session == session }.map(\.block)
            guard !blocks.isEmpty else {
                break
            }
            let runner = environment.runner
            let (view, blockSizes) = await Self.fetch(session, blocks: blocks, runner: runner)
            if let view, followers.keys.contains(where: { $0.session == session }) {
                views[session] = view
                failures[session] = nil
            } else if view == nil {
                failures[session] = await runner.isInstalled() ? .rexNotAnswering : .rexNotFound
            }
            for (block, size) in blockSizes {
                let pane = RexPaneID(block: block, session: session)
                if followers[pane] != nil {
                    sizes[pane] = size
                }
            }
        } while staleSessions.remove(session) != nil
        refreshes[session] = nil
    }

    // MARK: Placing

    /// One display-rate sample: Rex's windows (and, at 5 Hz, its preferences), then each pane's
    /// placement, reported when it changed.
    func tick() {
        guard !followers.isEmpty else {
            return
        }
        let now = environment.now()
        let windows = environment.windows()
        if now - lastPreferencesRead >= Self.preferencesInterval {
            lastPreferencesRead = now
            preferences = environment.preferences()
            pairing.learn(
                windows: windows, focusedSession: preferences.focusedSession,
                rexIsFrontmost: environment.isRexFrontmost())
        }
        if now - lastRefresh >= Self.refreshInterval {
            lastRefresh = now
            for session in Set(followers.keys.map(\.session)) {
                refresh(session)
            }
        }
        var order: [Int]?
        for pane in Array(followers.keys) {
            guard var follower = followers[pane] else {
                continue
            }
            let state = place(pane, &follower, windows: windows, now: now)
            let changed = state != follower.state
            follower.state = state
            followers[pane] = follower
            if changed {
                follower.onChange(state)
            } else if let placement = state.placement, let overlay = follower.overlayWindow {
                // Rex raised its window over the overlay (it activated, or a click): order it back.
                let current = order ?? environment.windowOrder()
                order = current
                if !Self.isOrdered(overlay, above: placement.rexWindowNumber, in: current) {
                    follower.onChange(state)
                }
            }
        }
    }

    private func place(_ pane: RexPaneID, _ follower: inout Follower, windows: [RexWindow], now: TimeInterval)
        -> PanePlacementState
    {
        guard let view = views[pane.session] else {
            return .hidden(failures[pane.session])
        }
        let rect: CGRect
        let floating: Bool
        switch view.placement(of: pane.block) {
        case .shown(let shownRect, let isFloating):
            (rect, floating) = (shownRect, isFloating)
        case .hidden(let why):
            return .hidden(Self.reason(for: why))
        }
        guard let size = sizes[pane] else {
            return .hidden(nil)
        }
        guard size.isDisplayed else {
            return .hidden(.notDisplayed)
        }
        let insets = preferences.insets
        let grid = grid(for: pane, follower)
        let window = RexWindowMatching.window(
            for: pane.session, label: view.label, among: windows, pairing: pairing
        ) { window in
            let body = RexPaneGeometry.body(of: rect, floating: floating, in: window.bounds, insets: insets).body
            return RexPaneGeometry.mismatch(of: grid, scale: self.environment.scale(window.bounds), with: body)
        }
        guard let window else {
            return .hidden(windows.isEmpty ? .rexWindowNotOnScreen : .unmatchedWindow)
        }
        let layout = LayoutKey(rect: rect, floating: floating, insets: insets, window: window.number)
        if layout != follower.layout {
            follower.layout = layout
            follower.settledAt = now + Self.settleDelay
        }
        guard now >= follower.settledAt else {
            return .hidden(nil)
        }
        let (body, radius) = RexPaneGeometry.body(of: rect, floating: floating, in: window.bounds, insets: insets)
        guard
            let frame = RexPaneGeometry.overlayFrame(
                body: body, grid: grid, scale: environment.scale(window.bounds),
                primaryScreenHeight: environment.primaryScreenHeight())
        else {
            return .hidden(.tooSmall)
        }
        return .placed(PanePlacement(frame: frame, rexWindowNumber: window.number, cornerRadius: radius))
    }

    /// The pane's grid as its client reported it; when that has no cell size, Rex's.
    private func grid(for pane: RexPaneID, _ follower: Follower) -> PaneGrid {
        if follower.grid.cellWidth <= 0 || follower.grid.cellHeight <= 0, let size = sizes[pane], size.cellWidth > 0,
            size.cellHeight > 0
        {
            var grid = follower.grid
            grid.cellWidth = size.cellWidth
            grid.cellHeight = size.cellHeight
            return grid
        }
        return follower.grid
    }
}

extension RexLayoutTracker {
    /// Whether `overlay` is in front of `rexWindow` in a front-to-back window list. A list
    /// without the Rex window says nothing (it may have just closed).
    static func isOrdered(_ overlay: Int, above rexWindow: Int, in order: [Int]) -> Bool {
        guard let rex = order.firstIndex(of: rexWindow) else {
            return true
        }
        guard let mine = order.firstIndex(of: overlay) else {
            return false
        }
        return mine < rex
    }

    nonisolated fileprivate static func fetch(
        _ session: String, blocks: [String], runner: any RexRunning
    ) async -> (RexSessionView?, [String: RexBlockSize]) {
        async let view = runner.sessionView(session)
        let sizes = await withTaskGroup(of: (String, RexBlockSize?).self) { group in
            for block in blocks {
                group.addTask { (block, await runner.blockSize(block, session: session)) }
            }
            var sizes: [String: RexBlockSize] = [:]
            for await (block, size) in group {
                sizes[block] = size
            }
            return sizes
        }
        return (await view, sizes)
    }

    /// What the pane's screen says for a block `session.view` doesn't show.
    static func reason(for hidden: RexBlockPlacement.HiddenReason) -> PaneHiddenReason? {
        switch hidden {
        case .missing: .closed
        case .inactiveWindow: .inactiveTab
        case .zoomed: .zoomed
        case .minimized: .minimized
        case .notLaidOut: nil
        }
    }
}

extension RexLayoutTracker {
    func focus(_ pane: RexPaneID) {
        guard followers[pane] != nil else {
            return
        }
        if !environment.isRexFrontmost() {
            environment.activateRex()
        }
        // Rex raises its window over the overlay when it activates; the tick orders it back.
        let runner = environment.runner
        Task.detached {
            _ = await runner.run(["focus", pane.block], timeout: .seconds(3))
        }
    }
}
