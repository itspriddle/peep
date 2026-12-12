import AppKit

/// Quits a launch that was only for Rex panes once it has nothing left to show (#134): the app
/// was launched hidden for `peep rex view` or `peep rex open` (`-PeepPaneLaunch YES`,
/// `AppDelegate.isPaneLaunch`), the last pane client disconnected, and no window is open. It
/// waits `gracePeriod` first, so `peep rex open` (which lists panes, then starts one) or a pane
/// reopening finds the app still running. A client connecting or a window opening in the
/// meantime cancels the wait, and the app never quits while a window is open.
@MainActor
final class PaneIdleQuit {
    static let defaultGracePeriod: Duration = .seconds(30)

    private let gracePeriod: Duration
    private let hasClients: @MainActor () -> Bool
    private let hasWindows: @MainActor () -> Bool
    private let quit: @MainActor () -> Void
    private var wait: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    private var observedCenter: NotificationCenter?

    /// `hasClients`: whether any pane client is connected (`PaneServer.hasConnections`).
    /// `hasWindows`: whether a window is open (`hasOpenWindows` in the app). `quit`: ends the
    /// app (`NSApp.terminate`).
    init(
        gracePeriod: Duration = defaultGracePeriod, hasClients: @escaping @MainActor () -> Bool,
        hasWindows: @escaping @MainActor () -> Bool = PaneIdleQuit.hasOpenWindows,
        quit: @escaping @MainActor () -> Void
    ) {
        self.gracePeriod = gracePeriod
        self.hasClients = hasClients
        self.hasWindows = hasWindows
        self.quit = quit
    }

    /// Whether the app is waiting out the grace period before quitting.
    var isWaiting: Bool { wait != nil }

    /// Cancels the wait whenever a window becomes key or main (the reader opened one).
    func observeWindows(center: NotificationCenter = .default) {
        observedCenter = center
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.update()
                    }
                })
        }
    }

    /// Stops waiting (until the next `update()`).
    func cancel() {
        wait?.cancel()
        wait = nil
    }

    isolated deinit {
        wait?.cancel()
        for observer in observers {
            observedCenter?.removeObserver(observer)
        }
    }

    /// Clients or windows changed: starts the wait when there are none, cancels it otherwise.
    func update() {
        guard !hasClients(), !hasWindows() else {
            cancel()
            return
        }
        guard wait == nil else {
            return
        }
        wait = Task { [weak self, gracePeriod] in
            try? await Task.sleep(for: gracePeriod)
            guard !Task.isCancelled, let self else {
                return
            }
            wait = nil
            // Checked again: a window may have opened without becoming key (the app is hidden).
            guard !hasClients(), !hasWindows() else {
                return
            }
            quit()
        }
    }

    /// Whether a window the reader can see or bring back is open: a visible window that can be
    /// main (document windows, Settings; not the panes' overlay panels), or a minimized one.
    static func hasOpenWindows() -> Bool {
        NSApp.windows.contains { window in
            (window.isVisible && window.canBecomeMain) || window.isMiniaturized
        }
    }
}
