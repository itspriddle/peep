import AppKit

/// The window's toolbar: an empty unified one, which only gives the titlebar its height. The
/// system title is hidden; the page card draws it in its top band (`DocumentCardView`), beside
/// the window buttons or the outline. It holds no buttons (the status bar has the toggles).
extension DocumentWindowController {
    static let toolbarIdentifier = NSToolbar.Identifier("now.peep.document")

    /// Called from `init`.
    func installToolbar() {
        guard let window else {
            return
        }
        let toolbar = NSToolbar(identifier: Self.toolbarIdentifier)
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        window.titleVisibility = .hidden
        windowTitleObservation = window.observe(\.title, options: [.initial]) { [weak self] window, _ in
            MainActor.assumeIsolated {
                self?.documentCard?.card.title = window.title
            }
        }
    }
}
