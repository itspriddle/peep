import Foundation

/// Settings > Reading's "Open Markdown clicked in Rex in a Rex pane" (#134), persisted in
/// `UserDefaults`, off by default. While it is on, an Open Documents event whose sender is Rex
/// (`DocumentController`) goes to `RexRouter`, which opens the file in a pane beside the clicked
/// one instead of a window. `peep rex setup` writes the same key.
///
/// UI tests get an in-memory value, off unless `-PeepUITestRexPanes YES`.
@MainActor
final class RexSettings {
    /// The app's setting; in memory under tests, which never read or write the reader's
    /// preference.
    static let shared = RexSettings(isPersistent: !UITestHooks.isUITesting && !AppDelegate.isHostingUnitTests)

    /// Posted (object: the settings) after `opensClicksInPanes` changes.
    static let didChangeNotification = Notification.Name("PeepRexSettingsDidChange")

    /// The `UserDefaults` key for `opensClicksInPanes`: a Bool, absent when off. `peep rex
    /// setup` writes it too; keep the two in step.
    static let key = "RexOpensClicksInPanes"

    private let defaults: UserDefaults
    private let isPersistent: Bool
    private var memoryValue: Bool

    init(defaults: UserDefaults = .standard, isPersistent: Bool = !UITestHooks.isUITesting) {
        self.defaults = defaults
        self.isPersistent = isPersistent
        memoryValue = isPersistent ? false : UITestHooks.opensRexClicksInPanes
    }

    /// Whether Markdown clicked in Rex opens in a Rex pane. A stored value that isn't a Bool
    /// (preferences are untrusted input) reads as off.
    var opensClicksInPanes: Bool {
        get {
            guard isPersistent else {
                return memoryValue
            }
            return defaults.object(forKey: Self.key) as? Bool ?? false
        }
        set {
            guard newValue != opensClicksInPanes else {
                return
            }
            if isPersistent {
                if newValue {
                    defaults.set(true, forKey: Self.key)
                } else {
                    defaults.removeObject(forKey: Self.key)
                }
            } else {
                memoryValue = newValue
            }
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }
}
