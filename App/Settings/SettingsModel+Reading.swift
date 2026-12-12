import Foundation

/// Settings > Reading's setters (`ReadingSettingsView`).
extension SettingsModel {
    /// Live reloads mark what changed (or stop), in every window; off clears open windows' marks.
    func setHighlightsChanges(_ highlights: Bool) {
        changeHighlightsSettings.isEnabled = highlights
        refresh()
    }

    /// Live reloads scroll to their first change (or stop), in every window, while highlights are on.
    func setScrollsToChanges(_ scrolls: Bool) {
        changeHighlightsSettings.scrollsToChanges = scrolls
        refresh()
    }

    /// Live reloads that change the text bring the window forward (or stop), in every window.
    func setRaisesWindowOnChange(_ raises: Bool) {
        raiseOnChangeSettings.isEnabled = raises
        refresh()
    }

    /// Markdown clicked in Rex opens in a Rex pane (or a window again), from the next click.
    func setOpensRexClicksInPanes(_ opens: Bool) {
        rexSettings.opensClicksInPanes = opens
        refresh()
    }
}
