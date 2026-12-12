import AppKit
import CoreGraphics
import PeepCore

/// What Rex's preferences say about its layout (M8): the chrome around its panes and the session
/// the reader last focused.
struct RexPreferences: Equatable {
    var insets: RexChromeInsets
    var focusedSession: String?
}

/// Everything `RexLayoutTracker` reads from outside (M8), so tests can drive it with fakes.
@MainActor
struct RexLayoutEnvironment {
    /// Runs `rex`.
    var runner: any RexRunning
    /// Rex's windows on screen, front to back.
    var windows: () -> [RexWindow]
    /// Every window on screen in the normal layer, front to back (window numbers): whether an
    /// overlay is still above its Rex window.
    var windowOrder: () -> [Int] = { [] }
    /// Rex's preferences, plus the reader's `PeepRexInsets` corrections.
    var preferences: () -> RexPreferences
    /// Whether Rex is the frontmost app.
    var isRexFrontmost: () -> Bool
    /// Makes the Rex app active (a click in an overlay while another app was active).
    var activateRex: () -> Void = {}
    /// The main screen's height, for flipping Core Graphics' coordinates to AppKit's.
    var primaryScreenHeight: () -> Double
    /// The backing scale of the screen showing a rectangle (Core Graphics' coordinates).
    var scale: (CGRect) -> Double
    /// A monotonic clock, in seconds.
    var now: () -> TimeInterval
    /// How long to wait before starting `rex events` again after it exits.
    var eventsRestartDelay: Duration = .seconds(2)
    /// Whether the tracker runs its own display-rate timer (tests call `tick()` instead).
    var schedulesTimer = true

    /// The real Rex, window server, preferences, and screens.
    static func live(runner: any RexRunning = RexCLI()) -> RexLayoutEnvironment {
        RexLayoutEnvironment(
            runner: runner, windows: RexWindowList.onScreen, windowOrder: RexWindowList.order,
            preferences: { RexPreferencesReader.read() },
            isRexFrontmost: {
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.hasPrefix(RexWindowList.bundlePrefix) == true
            },
            activateRex: {
                NSWorkspace.shared.runningApplications.first {
                    $0.activationPolicy == .regular
                        && $0.bundleIdentifier?.hasPrefix(RexWindowList.bundlePrefix) == true
                }?.activate()
            },
            primaryScreenHeight: { Double(NSScreen.screens.first?.frame.height ?? 0) },
            scale: { rect in
                let height = NSScreen.screens.first?.frame.height ?? 0
                let center = NSPoint(x: rect.midX, y: height - rect.midY)
                return Double(NSScreen.screens.first { $0.frame.contains(center) }?.backingScaleFactor ?? 2)
            },
            now: { ProcessInfo.processInfo.systemUptime })
    }
}

/// Rex's windows from the window server: no Screen Recording permission needed for bounds (titles
/// come back empty without it).
enum RexWindowList {
    static let bundlePrefix = "com.superlogical.rex"
    /// Smaller windows are Rex's panels and popovers, not its main windows.
    static let minimumSide = 200.0

    static func onScreen() -> [RexWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap(window(from:))
    }

    static func order() -> [Int] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap { entry in
            (entry[kCGWindowLayer as String] as? Int ?? 0) == 0 ? entry[kCGWindowNumber as String] as? Int : nil
        }
    }

    /// A Rex main window from one window server entry: owner Rex, the normal layer, big enough.
    static func window(from entry: [String: Any]) -> RexWindow? {
        guard let number = entry[kCGWindowNumber as String] as? Int,
            let owner = entry[kCGWindowOwnerName as String] as? String, owner == "Rex" || owner.hasPrefix("Rex "),
            (entry[kCGWindowLayer as String] as? Int ?? 0) == 0,
            let dictionary = entry[kCGWindowBounds as String] as? NSDictionary,
            let bounds = CGRect(dictionaryRepresentation: dictionary),
            bounds.width > minimumSide, bounds.height > minimumSide
        else {
            return nil
        }
        return RexWindow(number: number, title: entry[kCGWindowName as String] as? String ?? "", bounds: bounds)
    }
}

/// Reads Rex's `Workspace.*` preferences and Peep's `PeepRexInsets` corrections.
enum RexPreferencesReader {
    static func read(defaults: UserDefaults = .standard) -> RexPreferences {
        let domain = RexChromeInsets.preferencesDomain as CFString
        CFPreferencesAppSynchronize(domain)
        func value(_ key: String) -> Any? {
            CFPreferencesCopyAppValue("Workspace.\(key)" as CFString, domain)
        }
        var preferences: [String: Any] = [:]
        for key in RexChromeInsets.preferenceKeys {
            preferences[key] = value(key)
        }
        let overrides = defaults.dictionary(forKey: RexChromeInsets.overridesKey) ?? [:]
        let focused = (value("lastFocusedSession") as? Data).flatMap(RexWindowPairing.focusedSession(fromPreference:))
        return RexPreferences(
            insets: RexChromeInsets(preferences: preferences, overrides: overrides), focusedSession: focused)
    }
}
