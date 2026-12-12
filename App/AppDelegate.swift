import AppKit
import PeepCore

/// The app delegate. Peep uses the AppKit app lifecycle: `NSDocumentController` opens
/// `MarkdownDocument`s, each shown in a `DocumentWindowController`, and `MainMenu` builds the
/// menu bar. SwiftUI draws window content only.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let defaultViewerOffer = DefaultViewerOfferController()
    /// Opens the files of Peep's events: the direct one, and Open Documents events that carry
    /// Peep's parameters (through `DocumentController.eventOpener`).
    let documentOpener = DocumentOpener()
    /// The app-wide appearance (Settings and View > Appearance); injectable for tests.
    let appearanceSettings: AppearanceSettings
    /// Custom themes (#35); nil where they are off (hosted unit tests, UI tests without a
    /// themes folder).
    private(set) var customThemes: CustomThemeLibrary?
    /// App menu > Install Command Line Tool… (#70).
    let commandLineTool = CommandLineToolController()
    /// Sparkle (#81), or an inactive stand-in where updates are off (`SoftwareUpdates`): App menu
    /// > Check for Updates… and Settings > General's update rows.
    let updater: any SoftwareUpdating
    /// Publishes Quick Look's settings to its extension; nil in tests and builds without an
    /// App Group.
    private(set) var quickLookPublisher: QuickLookConfigurationPublisher?
    /// The Settings window, created the first time it is shown and reused after.
    private var settingsWindowController: SettingsWindowController?
    /// Where `peep rex view` panes connect (M8); nil while hosting unit tests.
    private(set) var paneServer: PaneServer?
    /// Whether this launch is only to serve a pane (`-PeepPaneLaunch YES`,
    /// `PaneConversation.launchArguments`): the launch shows no Open panel. Used up by the
    /// first `applicationShouldOpenUntitledFile(_:)`, so a later click on the Dock icon still
    /// shows it.
    private var isPaneLaunch = UserDefaults.standard.bool(forKey: "PeepPaneLaunch")
    /// `isPaneLaunch` as the launch began (never used up).
    private let launchedForPanes = UserDefaults.standard.bool(forKey: "PeepPaneLaunch")
    /// Quits a launch that was only for panes once the last pane is gone and no window is open
    /// (`PaneIdleQuit`); nil for every other launch.
    private(set) var paneIdleQuit: PaneIdleQuit?

    init(appearanceSettings: AppearanceSettings = .shared, updater: (any SoftwareUpdating)? = nil) {
        self.appearanceSettings = appearanceSettings
        self.updater = updater ?? SoftwareUpdates.makeUpdater()
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        LaunchTiming.mark("willFinishLaunching")
        // First: the web view's content process launches while the rest of the launch runs
        // (#40). Hosted unit tests make their own windows and web views, and set their own
        // appearances, so they never read the reader's.
        if !Self.isHostingUnitTests {
            followAppearanceSettings()
            WebViewPrewarmer.shared.prewarm()
        }
        MainMenu.install()
        // Open Documents events (Finder, `open`, `peep FILE` through Launch Services): AppKit
        // opens their files through the document controller, never `application(_:open:)`, so
        // Peep's parameters (`AppOpenParameters`, untrusted) are applied there (#67). AppKit may
        // open an event's files after the event, so its parameters are recorded as it arrives
        // (AppKit's own handler is installed by now, and still handles the event).
        if let controller = NSDocumentController.shared as? DocumentController {
            controller.eventOpener = documentOpener
            controller.rexRouter = Self.makeRexRouter()
            if !OpenDocumentsEventTap.install(log: controller.eventLog) {
                NSLog("peep: no Open Documents handler to record parameters in front of")
            }
        }
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleDirectOpen(_:withReplyEvent:)),
            forEventClass: AppOpenEvent.directEventClass, andEventID: AppOpenEvent.directEventID)
        // Before restoration: restored windows showing a custom theme switch to it as soon as
        // the first load (off the main thread) lands.
        if let folder = CustomThemeLibrary.folderURL {
            let library = CustomThemeLibrary(folder: folder, settings: .shared)
            library.start()
            customThemes = library
        }
        // Load highlight.js into its JavaScriptCore context off the main thread, so the first
        // document doesn't pay for it.
        Task.detached(priority: .utility) {
            HighlightJSHighlighter.shared.prepare()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LaunchTiming.mark("didFinishLaunching")
        if !Self.isHostingUnitTests {
            defaultViewerOffer.start()
        }
        // Sparkle schedules its first check itself (and asks about automatic checks on the second
        // launch); an inactive updater does nothing.
        updater.start()
        startQuickLookPublisher()
        startPaneServer()
        openUITestDocuments(UITestHooks.documentsToOpen[...])
    }

    /// Quick Look's settings (`QuickLookConfigurationPublisher`): never under tests, which must
    /// not write the reader's App Group.
    private func startQuickLookPublisher() {
        guard !Self.isHostingUnitTests, !UITestHooks.isUITesting,
            let store = QuickLookConfigurationPublisher.appGroupStore()
        else {
            return
        }
        let publisher = QuickLookConfigurationPublisher(
            themeSettings: .shared, markdownSettings: .shared, themesFolder: customThemes?.folder, store: store)
        publisher.start()
        quickLookPublisher = publisher
    }

    /// Where files clicked in Rex go (#134): none while hosting unit tests (they set their
    /// own), a stand-in under UI tests (which never run Rex), else the embedded helper.
    private static func makeRexRouter() -> (any RexRouting)? {
        guard !isHostingUnitTests else {
            return nil
        }
        #if DEBUG
            if UITestHooks.isUITesting {
                return UITestRexRouter()
            }
        #endif
        return RexRouter()
    }

    /// Rex panes' socket (`PaneServer`): not while hosting unit tests, which start their own.
    private func startPaneServer() {
        guard !Self.isHostingUnitTests else {
            return
        }
        let server = PaneServer.forThisApp()
        do {
            try server.start()
            paneServer = server
        } catch {
            NSLog("peep: Rex panes are unavailable: %@", String(describing: error))
        }
        guard launchedForPanes, paneServer != nil else {
            return
        }
        let idleQuit = PaneIdleQuit(
            hasClients: { [weak server] in server?.hasConnections ?? false }, quit: { NSApp.terminate(nil) })
        idleQuit.observeWindows()
        server.onConnectionsChange = { [weak idleQuit] in idleQuit?.update() }
        paneIdleQuit = idleQuit
        // A client that gave up before connecting still leaves the launch to quit.
        idleQuit.update()
    }

    /// Opens the UI test's documents one after another, so a repeated path finds the first open.
    private func openUITestDocuments(_ urls: ArraySlice<URL>) {
        guard let url = urls.first else {
            return
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { [weak self] _, _, error in
            if let error {
                NSLog("peep: UI test document failed to open: %@", error.localizedDescription)
            }
            MainActor.assumeIsolated {
                self?.openUITestDocuments(urls.dropFirst())
            }
        }
    }

    /// Peep's direct open event (`AppOpenEvent.Kind.direct`): the CLI sends it to this copy when
    /// Launch Services can't (another copy with the same bundle id runs, or a sandboxed caller).
    /// Same files and parameters as an Open Documents event, opened the same way.
    @objc func handleDirectOpen(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        let urls = AppOpenEvent.files(in: event)
        guard !urls.isEmpty else {
            return
        }
        documentOpener.open(urls, parameters: AppOpenParameters(event: event))
        NSApp.activate()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// A viewer has no untitled documents. When launched with no documents to open and no
    /// windows to restore, or reactivated from the Dock with no visible windows, show the Open
    /// panel instead (#22). Opening files (Finder, Dock drop, `peep FILE`) and restoring windows
    /// skip this, as AppKit only asks when nothing else opened.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if isPaneLaunch {
            isPaneLaunch = false
            return false
        }
        return !Self.isHostingUnitTests && !UITestHooks.isUITesting
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        NSDocumentController.shared.openDocument(nil)
        return true
    }

    /// Quitting ends every `peep --wait` (#69); windows don't close one by one on quit.
    func applicationWillTerminate(_ notification: Notification) {
        documentOpener.waits.notifyAll()
        paneServer?.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// App menu > About Peep: the standard panel with the acknowledgements as credits (#85).
    @objc func showAboutPanel(_ sender: Any?) {
        AboutPanel.show()
    }

    /// App menu > Settings… (`SettingsMenu`): shows the one Settings window.
    @objc func showSettings(_ sender: Any?) {
        let controller = settingsWindowController ?? makeSettingsWindowController()
        settingsWindowController = controller
        controller.show()
    }

    private func makeSettingsWindowController() -> SettingsWindowController {
        var openThemesFolder: (@MainActor () -> Void)?
        if let library = customThemes {
            openThemesFolder = { library.openFolder() }
        }
        return SettingsWindowController(
            model: SettingsModel(
                appearanceSettings: appearanceSettings, updater: updater, defaultViewerOffer: defaultViewerOffer,
                openThemesFolder: openThemesFolder))
    }

    /// View > Theme > Open Themes Folder and Settings' button: creates the folder if needed and
    /// shows it in Finder.
    @objc func openThemesFolder(_ sender: Any?) {
        customThemes?.openFolder()
    }

    /// App menu > Install / Repair / Uninstall Command Line Tool… (`CommandLineToolMenu`).
    @objc func installCommandLineTool(_ sender: Any?) {
        Task { await commandLineTool.run() }
    }

    /// App menu > Check for Updates… (`UpdatesMenu`, #81).
    @objc func checkForUpdates(_ sender: Any?) {
        updater.checkForUpdates()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(checkForUpdates(_:)):
            return updater.canCheckForUpdates
        case #selector(openThemesFolder(_:)):
            return customThemes != nil
        case #selector(chooseAppearance(_:)):
            return validateAppearanceItem(menuItem)
        case #selector(installCommandLineTool(_:)):
            menuItem.isHidden = !commandLineTool.isAvailable
            menuItem.title = commandLineTool.currentAction().menuTitle
            return commandLineTool.isAvailable
        default:
            return true
        }
    }

    /// Whether the app is the host for `AppTests`, where a modal Open panel would block the run.
    static var isHostingUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
