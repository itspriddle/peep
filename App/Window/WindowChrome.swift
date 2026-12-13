import Observation
import PeepCore
import SwiftUI

/// The theme colors of what `DocumentView` draws around the page (the status bar). The window
/// controller sets `background` with its theme (`applyTheme()`); the window's AppKit chrome
/// (surface, card, sidebar) is painted by `applyWindowChrome()`.
@MainActor
@Observable
final class WindowChrome {
    /// The window's theme background.
    var background: ThemeBackground

    init(background: ThemeBackground = ThemeRegistry.bundled.defaultTheme.background) {
        self.background = background
    }

    /// The colors for the appearance a view is drawn in (`colorScheme`, the system's), and the
    /// scheme its controls and text use: the one that contrasts with the background, which
    /// needn't be the system's (a custom theme with one dark background, in Light mode).
    func colors(in colorScheme: ColorScheme) -> Colors {
        let isDark = colorScheme == .dark
        let background = isDark ? background.dark : background.light
        return Colors(background: background, contentScheme: background.isDark ? .dark : .light)
    }

    struct Colors: Equatable {
        let background: ThemeColor
        let contentScheme: ColorScheme
    }
}

extension Color {
    init(_ color: ThemeColor) {
        self.init(nsColor: NSColor(color))
    }
}
