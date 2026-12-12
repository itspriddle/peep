import AppKit
import PeepCore

/// What Edit > Copy Markdown Source and Copy as HTML put on the pasteboard (#26).
@MainActor
enum DocumentPasteboard {
    /// The Markdown UTI, offered beside plain text so Markdown-aware apps can recognize it.
    static let markdownType = NSPasteboard.PasteboardType("net.daringfireball.markdown")

    /// Writes the whole file's source as plain text and as Markdown.
    static func writeMarkdownSource(_ source: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, markdownType], owner: nil)
        pasteboard.setString(source, forType: .string)
        pasteboard.setString(source, forType: markdownType)
    }

    /// Writes an HTML fragment as `text/html` (rich paste) and as plain text (its markup, for
    /// pasting into an editor).
    static func writeHTML(_ html: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.declareTypes([.html, .string], owner: nil)
        pasteboard.setString(html, forType: .html)
        pasteboard.setString(html, forType: .string)
    }

    /// Writes a page selection (a Rex pane's copy key, M8): `text` as plain text and `html` as
    /// `text/html`, like the window's Edit > Copy. HTML that mentions an internal `peep-doc` URL
    /// (`PasteboardLinkRewriter` would change it) is left out, so only the text is written then.
    static func writeSelection(text: String, html: String, token: String, to pasteboard: NSPasteboard) {
        let htmlEntry = PasteboardLinkRewriter.Entry(
            type: NSPasteboard.PasteboardType.html.rawValue, data: Data(html.utf8))
        let keepsHTML = !html.isEmpty && PasteboardLinkRewriter.rewrite([htmlEntry], token: token) == nil
        let types: [NSPasteboard.PasteboardType] = keepsHTML ? [.html, .string] : [.string]
        pasteboard.clearContents()
        pasteboard.declareTypes(types, owner: nil)
        if keepsHTML {
            pasteboard.setString(html, forType: .html)
        }
        pasteboard.setString(text, forType: .string)
    }

    /// Writes a link for Copy Link (#42): its URL as a URL and as plain text. `url` must come
    /// from `CopyableLink` (never an internal `peep-doc` URL). A `file:` URL is written as
    /// `public.url` text only, not as a file reference, so pasting it in Finder doesn't copy
    /// the file.
    static func writeLink(_ url: URL, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.declareTypes([.URL, .string], owner: nil)
        pasteboard.setString(url.absoluteString, forType: .URL)
        pasteboard.setString(url.absoluteString, forType: .string)
    }

    /// Writes an image for Copy Image: the file's own bytes under its type, and a PNG of it
    /// (drawn by the page) for apps that take only bitmaps, or for an SVG. A PNG file is
    /// written once, as is. No URL and no HTML, so no internal `peep-doc` URL.
    static func writeImage(original: LocalImage?, png: Data?, to pasteboard: NSPasteboard) {
        var entries: [(type: NSPasteboard.PasteboardType, data: Data)] = []
        if let original, original.format == .png {
            entries.append((.png, original.data))
        } else {
            if let png {
                entries.append((.png, png))
            }
            if let original {
                entries.append((NSPasteboard.PasteboardType(original.format.typeIdentifier), original.data))
            }
        }
        pasteboard.clearContents()
        pasteboard.declareTypes(entries.map(\.type), owner: nil)
        for entry in entries {
            pasteboard.setData(entry.data, forType: entry.type)
        }
    }

    /// The rendered body fragment Copy as HTML copies: the default render options with the
    /// `preferences` the window's page was rendered with (Settings > Markdown, #55: flavor,
    /// frontmatter display, built-in preprocessors), the same output as `peep --html` without the
    /// page around it. No `data-source-line` annotations, and remote images are kept as written
    /// (the viewer's placeholders are display only; nothing is loaded by copying). Wiki links
    /// resolve from `documentURL` like the window's (#53), to paths relative to the document.
    /// With `processedHTML` (the custom processor's output for `source`'s body, #106) the body is
    /// that HTML, sanitized, as `peep --html --processor` writes it.
    nonisolated static func copyableHTML(
        for source: String, processedHTML: String? = nil, preferences: MarkdownPreferences = .default,
        documentURL: URL? = nil
    ) -> String {
        var options = RenderOptions()
        preferences.apply(to: &options)
        let resolver = DocumentWikiLinks.resolver(
            forDocumentAt: documentURL, linkRoot: DocumentContent.linkRoot(forDocumentAt: documentURL))
        let renderer = HTMLRenderer(options: options, wikiLinkResolver: resolver)
        guard let processedHTML else {
            return renderer.render(source).html
        }
        return renderer.render(processedHTML: processedHTML, of: renderer.prepare(source)).html
    }
}
