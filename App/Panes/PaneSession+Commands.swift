import AppKit
import PeepCore

/// A pane's scroll and copy keys (M8): the overlay never has the keyboard, so `peep rex view`
/// sends them.
extension PaneSession {
    func scroll(_ scroll: PaneScroll) async {
        guard let coordinator = renderer?.coordinator, coordinator.hasLoadedPage else {
            return
        }
        try? await coordinator.scroll(scroll, smooth: scrollsSmoothly)
    }

    /// Copies the page's selection to `pasteboard` as plain text and HTML, and says so on the
    /// status line.
    func copySelection() async {
        guard let coordinator = renderer?.coordinator, coordinator.hasLoadedPage,
            let selection = try? await coordinator.selection()
        else {
            send(.status("Nothing selected"))
            return
        }
        DocumentPasteboard.writeSelection(
            text: selection.text, html: selection.html, token: coordinator.localResources.token, to: pasteboard)
        send(.status("Copied"))
    }
}
