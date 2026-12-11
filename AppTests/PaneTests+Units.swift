import AppKit
import Foundation
import PeepCore
import Testing

@testable import PeepApp

/// Rex pane parts that need no page: tile expiry, raster layout, theme choice.
extension PaneTests {
    @Test("tiles the terminal never takes are unlinked after their lifetime")
    func expiry() throws {
        let store = PaneTileStore(lifetime: .seconds(30))
        let name = try store.store(Data([1, 2, 3, 4]))
        store.removeExpired(now: .now + .seconds(10))
        #expect(SharedMemory.exists(name: name))
        store.removeExpired(now: .now + .seconds(31))
        #expect(!SharedMemory.exists(name: name))
        #expect(store.names.isEmpty)
    }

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

    @Test("tiles are RGBA rows from the top down, 4 bytes a pixel, no padding (kitty's t=s layout)")
    func rasterLayout() throws {
        // A 4 by 2 point PDF page, red on top, blue below.
        let pdf = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 4, height: 2)
        let consumer = try #require(CGDataConsumer(data: pdf as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 1))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 1, width: 4, height: 1))
        context.endPDFPage()
        context.closePDF()
        let bytes = try #require(
            PaneRenderer.rasterize(pdf: pdf as Data, width: 8, height: 4, background: ThemeColor(0x00_00_00)))
        #expect(bytes.count == 8 * 4 * 4)
        let first = Array(bytes[0..<4])
        let last = Array(bytes[(bytes.count - 4)...])
        #expect(first[0] > 200 && first[2] < 50 && first[3] == 255, "the first row is the top: \(first)")
        #expect(last[2] > 200 && last[0] < 50 && last[3] == 255, "the last row is the bottom: \(last)")
    }

    /// Whether `bytes` (RGBA) has a pixel that isn't `background`.
    static func hasInk(_ bytes: Data, background: ThemeColor) -> Bool {
        stride(from: 0, to: bytes.count - 3, by: 4).contains { index in
            bytes[index] != background.red || bytes[index + 1] != background.green
                || bytes[index + 2] != background.blue
        }
    }
}
