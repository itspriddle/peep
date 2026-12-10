import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// A document tells whatever shows it, window or not, of content and render activity changes
/// (#130): the hook a Rex pane uses to display a document without a window.
@MainActor
@Suite("Document content observers", .serialized, .timeLimit(.minutes(1)))
struct DocumentContentObserverTests {
    /// Records what it hears, with the document's state at that moment.
    final class RecordingObserver: DocumentContentObserver {
        weak var document: MarkdownDocument?
        var titles: [String?] = []
        var renderActivity: [Bool] = []

        func documentContentDidChange() {
            titles.append(document?.content?.page.title)
        }

        func renderActivityDidChange() {
            renderActivity.append(document?.isRendering ?? false)
        }
    }

    @Test("an observer without a window hears each new content and the render activity around it")
    func observerWithoutWindow() async throws {
        let url = try MarkdownDocumentTests.temporaryFile("# First")
        let document = try MarkdownDocument(contentsOf: url, ofType: MarkdownDocumentTests.markdownType)
        defer { document.close() }
        let observer = RecordingObserver()
        observer.document = document
        document.addContentObserver(observer)
        document.addContentObserver(observer)  // registering twice is one registration
        await document.pendingRender?.value
        #expect(observer.titles == ["First"])
        #expect(observer.renderActivity == [false], "the first render was already running")
        #expect(document.windowControllers.isEmpty)

        try Data("# Second".utf8).write(to: url)
        try document.revert(toContentsOf: url, ofType: MarkdownDocumentTests.markdownType)
        await document.pendingRender?.value
        #expect(observer.titles == ["First", "Second"])
        #expect(observer.renderActivity == [false, true, false])

        document.removeContentObserver(observer)
        try Data("# Third".utf8).write(to: url)
        try document.revert(toContentsOf: url, ofType: MarkdownDocumentTests.markdownType)
        await document.pendingRender?.value
        #expect(observer.titles == ["First", "Second"], "removed observers hear nothing")
    }

    @Test("observers are held weakly")
    func weakObservers() async throws {
        let url = try MarkdownDocumentTests.temporaryFile("# First")
        let document = try MarkdownDocument(contentsOf: url, ofType: MarkdownDocumentTests.markdownType)
        defer { document.close() }
        weak var released: RecordingObserver?
        do {
            let observer = RecordingObserver()
            document.addContentObserver(observer)
            released = observer
        }
        #expect(released == nil)
        await document.pendingRender?.value
        #expect(document.content?.page.title == "First")
    }

    @Test("a window registers as an observer while it belongs to the document")
    func windowRegisters() async throws {
        let url = try MarkdownDocumentTests.temporaryFile("# First")
        let document = try MarkdownDocument(contentsOf: url, ofType: MarkdownDocumentTests.markdownType)
        document.makeWindowControllers()
        let controller = try #require(document.windowControllers.first as? DocumentWindowController)
        let observer = RecordingObserver()
        observer.document = document
        document.addContentObserver(observer)
        await document.pendingRender?.value
        #expect(controller.window?.title == "First", "the window displayed the content")
        #expect(observer.titles == ["First"], "alongside another observer")
        document.close()
    }
}
