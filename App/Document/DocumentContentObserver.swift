import Foundation

/// Something that shows a `MarkdownDocument`'s content: a document window
/// (`DocumentWindowController`), or anything else that displays a document without a window.
/// Observers register with `MarkdownDocument.addContentObserver(_:)`; the document holds them
/// weakly and tells them in the order they registered.
@MainActor
protocol DocumentContentObserver: AnyObject {
    /// Called after every `MarkdownDocument.setContent(_:changes:textChanged:)` (a first load, a
    /// revert, a live reload, or a Settings re-render).
    func documentContentDidChange()

    /// Called when `MarkdownDocument.isRendering` changes.
    func renderActivityDidChange()
}

/// A document's observers, held weakly, in the order they registered.
@MainActor
final class ContentObserverList {
    private struct Entry {
        weak var observer: (any DocumentContentObserver)?
    }

    private var entries: [Entry] = []

    /// Adds `observer`; a no-op if it is already in the list.
    func add(_ observer: any DocumentContentObserver) {
        guard !entries.contains(where: { $0.observer === observer }) else {
            return
        }
        entries.append(Entry(observer: observer))
    }

    func remove(_ observer: any DocumentContentObserver) {
        entries.removeAll { $0.observer === observer || $0.observer == nil }
    }

    /// The live observers, in order (gone ones dropped).
    func current() -> [any DocumentContentObserver] {
        entries.removeAll { $0.observer == nil }
        return entries.compactMap(\.observer)
    }
}

extension MarkdownDocument {
    /// Starts telling `observer` of content and render activity changes (#130); a no-op if it
    /// already observes. Held weakly.
    func addContentObserver(_ observer: any DocumentContentObserver) {
        contentObservers.add(observer)
    }

    /// Stops telling `observer`.
    func removeContentObserver(_ observer: any DocumentContentObserver) {
        contentObservers.remove(observer)
    }
}
