import PeepCore
import WebKit

/// The bridge calls a Rex pane's keys use (M8): `peep.scrollPage` and `peep.selection` in
/// `App/Scripts/DocumentBridge.js`, values passed as arguments.
extension WebViewCoordinator {
    /// Scrolls the page by `scroll`'s amount, smoothly when `smooth` (and the reader doesn't
    /// prefer reduced motion).
    func scroll(_ scroll: PaneScroll, smooth: Bool) async throws {
        _ = try await callBridge(
            "return peep.scrollPage(kind, smooth);", arguments: ["kind": scroll.rawValue, "smooth": smooth])
    }

    /// The page's selected text and its HTML, or nil when nothing is selected.
    func selection() async throws -> (text: String, html: String)? {
        let result = try await callBridge("return peep.selection();")
        guard let object = result as? [String: Any], let text = object["text"] as? String, !text.isEmpty else {
            return nil
        }
        return (text, object["html"] as? String ?? "")
    }
}
