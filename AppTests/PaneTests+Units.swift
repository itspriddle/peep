import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Rex pane parts that need no page: theme choice.
extension PaneTests {
    @Test("resolves the client's theme: an id, else the terminal's palette, else the default")
    func themes() {
        let session = Self.makeSession(Recorder())
        let byID = session.resolve(PaneTheme(themeID: "serif", palette: Self.palette, isDark: true))
        #expect(byID.0.id == "serif")
        #expect(byID.isDark)
        let terminal = session.resolve(PaneTheme(palette: Self.palette, isDark: false))
        #expect(terminal.0.id == Theme.terminalID)
        #expect(terminal.isDark, "the palette's background decides")
        let fallback = session.resolve(PaneTheme(isDark: false))
        #expect(fallback.0.id == ThemeSettings.shared.defaultTheme.id)
        #expect(PaneRenderer.paneTheme(Theme.github).stylesheet.hasSuffix(PaneRenderer.paneStylesheet))
        #expect(PaneRenderer.paneTheme(PaneRenderer.paneTheme(Theme.github)) == PaneRenderer.paneTheme(Theme.github))
    }
}
