import XCTest

/// "Open Markdown clicked in Rex in a Rex pane" (Settings > Reading, #134): the row toggles,
/// and with it on, a file Rex sends (`-PeepUITestRexSender`: the next open, through a stand-in
/// router; no real Rex) opens no window.
@MainActor
final class RexPanesUITests: XCTestCase {
    private var peep: PeepUITestApp?

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        peep?.terminate()
        peep = nil
    }

    func testSettingsRowToggles() throws {
        let peep = try PeepUITestApp.launch(openingFixture: "smoke.md")
        self.peep = peep
        let settings = peep.openSettings()
        peep.showSettingsPane("Reading")
        let toggle = settings.checkBoxes["settings-rex-panes"]
        XCTAssertTrue(toggle.waitForExistence(timeout: PeepUITestApp.defaultTimeout))
        XCTAssertEqual(toggle.value as? Int, 0, "off by default")
        toggle.click()
        XCTAssertEqual(toggle.value as? Int, 1)
        toggle.click()
        XCTAssertEqual(toggle.value as? Int, 0)
    }

    func testFileFromRexOpensNoWindow() throws {
        // The first file is the one "Rex" sends; the second opens normally, after it.
        let paths = try ["live-reload.md", "content-width.md"].map {
            try Fixtures.url(named: $0).path(percentEncoded: false)
        }
        let peep = PeepUITestApp.launch(
            arguments: [
                "-PeepUITestOpen", PeepUITestApp.propertyListArray(paths), "-PeepUITestRexSender", "YES",
                "-PeepUITestRexPanes", "YES",
            ])
        self.peep = peep
        _ = peep.waitForWindow(titled: "Content Width Fixture")
        XCTAssertFalse(peep.window(titled: "Live Reload Fixture").exists)
        XCTAssertEqual(peep.app.windows.count, 1)
    }
}
