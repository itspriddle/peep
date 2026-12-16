import AppKit
import PeepCore
import SwiftUI
import Testing

@testable import PeepApp

/// The window's chrome blends with its theme: the window and outline show the theme's chrome
/// surface, the page card its background and border colors, the status bar its background, and
/// the title stays legible on a background whose darkness doesn't match the system appearance.
@MainActor
@Suite("Window chrome", .serialized, .timeLimit(.minutes(1)))
final class WindowChromeTests: DocumentWindowTestCase {
    /// A custom-style theme with one dark background in both appearances.
    static let midnight = Theme(
        id: "midnight", displayName: "Midnight",
        background: ThemeBackground(light: ThemeColor(0x10_14_20), dark: ThemeColor(0x10_14_20)), stylesheet: "")

    func resolved(_ color: NSColor?, in name: NSAppearance.Name) -> NSColor? {
        var result: NSColor?
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            result = color?.usingColorSpace(.sRGB)
        }
        return result
    }

    @Test("the titlebar is transparent over the chrome surface, with the page in a card")
    func titlebar() async throws {
        defer { closeAll() }
        let (_, controller) = try await open()
        let window = try #require(controller.window)
        #expect(window.titlebarAppearsTransparent)
        #expect(window.titlebarSeparatorStyle == .none)
        #expect(window.styleMask.contains(.fullSizeContentView))
        #expect(window.toolbarStyle == .unified)
        #expect(window.toolbar?.allowsUserCustomization == false)
        let background = Theme.github.background
        let surface = background.chromeSurface
        #expect(resolved(window.backgroundColor, in: .aqua) == NSColor(surface.light).usingColorSpace(.sRGB))
        #expect(resolved(window.backgroundColor, in: .darkAqua) == NSColor(surface.dark).usingColorSpace(.sRGB))
        #expect(controller.chrome.background == background)
        let card = try #require(controller.documentCard?.card)
        #expect(resolved(card.backgroundColor, in: .aqua) == NSColor(background.light).usingColorSpace(.sRGB))
        #expect(
            resolved(card.borderColor, in: .darkAqua) == NSColor(background.dark.chromeBorder).usingColorSpace(.sRGB))
        #expect(card.isDescendant(of: try #require(window.contentView)))
    }

    @Test("the sidebar drags by the card's border, not by the invisible divider beside it")
    func dividerGrabArea() async throws {
        defer { closeAll() }
        let (_, controller) = try await open()
        let window = try #require(controller.window)
        let splitViewController = try #require(window.contentViewController as? ChromeSplitViewController)
        let splitView = splitViewController.splitView
        let card = try #require(controller.documentCard?.card)

        /// The view a click lands on, `offset` points right of the card's border.
        func hit(_ offset: CGFloat) -> NSView? {
            let border = card.convert(card.bounds, to: splitView).minX
            let point = NSPoint(x: border + offset, y: splitView.bounds.midY)
            return splitView.hitTest(splitView.convert(point, to: splitView.superview))
        }

        controller.setOutlineVisible(true, animated: false)
        window.layoutIfNeeded()
        let overlap = ChromeSplitViewController.cardOverlap
        for offset in [1 - DocumentCardViewController.inset, 0.5, overlap - 1] {
            #expect(hit(offset) === splitView, "\(offset) pt from the border")
        }
        #expect(hit(overlap + 2) !== splitView, "the page keeps its clicks")
        #expect(hit(-DocumentCardViewController.inset - 2) !== splitView, "the outline keeps its clicks")

        controller.setOutlineVisible(false, animated: false)
        window.layoutIfNeeded()
        #expect(hit(overlap - 1) !== splitView, "nothing to drag with the outline hidden")
    }

    @Test("switching themes recolors the chrome")
    func themeSwitch() async throws {
        defer { closeAll() }
        let (_, controller) = try await open()
        controller.setTheme(id: Theme.serif.id)
        #expect(controller.chrome.background == Theme.serif.background)
        let window = try #require(controller.window)
        for (name, color) in [
            (NSAppearance.Name.aqua, Theme.serif.background.light), (.darkAqua, Theme.serif.background.dark),
        ] {
            let surface = NSColor(color.chromeSurface).usingColorSpace(.sRGB)
            #expect(resolved(window.backgroundColor, in: name) == surface, "titlebar, \(name.rawValue)")
            #expect(
                resolved(controller.outlineController.chromeView.backgroundColor, in: name) == surface,
                "sidebar, \(name.rawValue)")
            let card = try #require(controller.documentCard?.card)
            #expect(
                resolved(card.backgroundColor, in: name) == NSColor(color).usingColorSpace(.sRGB),
                "card, \(name.rawValue)")
            #expect(
                resolved(card.borderColor, in: name) == NSColor(color.chromeBorder).usingColorSpace(.sRGB),
                "card outline, \(name.rawValue)")
        }
    }

    @Test("a theme from the document's frontmatter colors the chrome")
    func documentTheme() async throws {
        defer { closeAll() }
        let (_, controller) = try await open("---\npeep:\n  theme: serif\n---\n# Title\n")
        #expect(controller.chrome.background == Theme.serif.background)
        let window = try #require(controller.window)
        let surface = NSColor(Theme.serif.background.dark.chromeSurface).usingColorSpace(.sRGB)
        #expect(resolved(window.backgroundColor, in: .darkAqua) == surface)
        #expect(resolved(controller.outlineController.chromeView.backgroundColor, in: .darkAqua) == surface)
    }

    @Test("a dark background in Light mode gets a dark titlebar and sidebar, and the page stays light")
    func mismatchedBackground() async throws {
        defer { closeAll() }
        let settings = themeSettings(registry: ThemeRegistry.bundled.adding([Self.midnight]))
        let (_, controller) = try await open(themeSettings: settings, appearance: .aqua)
        let window = try #require(controller.window)
        let titlebar = try #require(controller.titlebarContainer)
        #expect(titlebar.appearance == nil)

        controller.setTheme(id: Self.midnight.id)
        #expect(window.appearance?.name == .aqua, "the window's own appearance is never changed")
        #expect(titlebar.appearance?.name == .darkAqua)
        #expect(controller.outlineController.view.appearance?.name == .darkAqua, "the sidebar is chrome")
        #expect(controller.documentCard?.card.titleLabel.appearance?.name == .darkAqua, "the title is chrome")
        #expect(
            controller.coordinator.webView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        #expect(
            resolved(controller.outlineController.chromeView.backgroundColor, in: .darkAqua)
                == NSColor(Self.midnight.background.light.chromeSurface).usingColorSpace(.sRGB),
            "the sidebar keeps the light-appearance surface under its dark appearance")

        // The window's appearance changes (the app's, or set on the window): the chrome follows.
        window.appearance = NSAppearance(named: .darkAqua)
        #expect(titlebar.appearance == nil, "dark background, dark window: nothing to force")
        #expect(controller.outlineController.view.appearance == nil)
        // Views take a new window appearance on AppKit's next pass, not synchronously.
        try await until("the page follows the window") {
            controller.coordinator.webView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }

        window.appearance = NSAppearance(named: .aqua)
        controller.setTheme(id: Theme.github.id)
        #expect(titlebar.appearance == nil)
        #expect(controller.outlineController.view.appearance == nil)
    }

    @Test("a window opened dark with a dark-background default theme shows the page dark")
    func darkWindowForDarkDefault() async throws {
        defer { closeAll() }
        let settings = themeSettings(registry: ThemeRegistry.bundled.adding([Self.midnight]))
        settings.defaultThemeID = Self.midnight.id
        let (_, controller) = try await open(themeSettings: settings, appearance: .darkAqua)
        #expect(
            controller.coordinator.webView.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        #expect(controller.titlebarContainer?.appearance == nil)
    }

    @Test("status bar colors follow the system appearance; its contents contrast with the background")
    func statusBarColors() {
        let chrome = WindowChrome(background: Theme.github.background)
        let light = chrome.colors(in: .light)
        #expect(light.background == Theme.github.background.light)
        #expect(light.contentScheme == .light)
        #expect(chrome.colors(in: .dark).contentScheme == .dark)

        chrome.background = Self.midnight.background
        #expect(chrome.colors(in: .light).contentScheme == .dark)
    }
}
