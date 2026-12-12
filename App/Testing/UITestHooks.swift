import Foundation

/// Launch hooks for `AppUITests`, read from the argument domain of `UserDefaults` (launch
/// arguments `-Key value`).
///
/// The hooks exist in Debug builds only. In Release builds every property reports "not testing"
/// and the argument names are not compiled in, so a shipped app ignores them.
///
/// - `-PeepUITesting YES`: the app is driven by a UI test. It skips the Open panel at launch and
///   suppresses first-run prompts. Features that show a first-run prompt (e.g. #23's offer to
///   become the default Markdown viewer) must check `suppressesFirstRunPrompts` before showing it.
///   Links that would leave the app (browser, Finder) are shown in the link status overlay
///   instead (`opensLinksOutsideApp`).
/// - `-PeepUITestOpen <path>`: open the document at an absolute path once launched, without the
///   Open panel. A property-list array (`-PeepUITestOpen '("/a.md", "/b.md")'`) opens several,
///   in order.
/// - `-PeepUITestThemesFolder <path>`: read custom themes (#35) from this absolute path
///   instead of `~/Library/Application Support/Peep/Themes`. Without it a UI-test launch loads
///   no custom themes, so tests never read or create the reader's folder.
/// - `-PeepUITestPreprocessor <path>`: start with the custom preprocessor (#57) on, running the
///   executable at this absolute path with no arguments (`CustomProgramSettings.preprocessor`,
///   in memory). Without it a UI-test launch has no preprocessor, whatever the reader set.
/// - `-PeepUITestProcessor <path>`: the same for the custom processor (#106)
///   (`CustomProgramSettings.processor`).
/// - `-PeepUITestRenderDelay <seconds>`: every render (first renders, live reloads, Settings
///   re-renders) waits this long off the main actor before it starts, so a test can see the
///   slow-render indicator (#58) without depending on how fast the machine is. The wait is
///   cancelled with the render. At most 30 seconds.
/// - `-PeepUITestCommandLineToolFolder <path>`: App menu > Install Command Line Tool… (#70)
///   offers only this absolute folder. Without it a UI-test launch offers none (the item is
///   hidden), so tests never touch `/usr/local/bin` or `~/.local/bin`.
/// - `-PeepUITestCollapsibleSections YES`: start with collapsible sections on
///   (`CollapsibleSectionsSettings`, in memory). Without it a UI-test launch has them off.
/// - `-PeepUITestChangeHighlights YES`: start with "Highlight changes when a file is saved" on
///   (`ChangeHighlightsSettings`, in memory). Without it a UI-test launch has it off.
/// - `-PeepUITestScrollToChanges YES`: start with "Scroll to the first change" on
///   (`ChangeHighlightsSettings.scrollsToChanges`, in memory). Without it a UI-test launch has it off.
/// - `-PeepUITestRaiseOnChange YES`: start with "Bring the window to the front when a file is
///   saved" on (`RaiseOnChangeSettings`, in memory). Without it a UI-test launch has it off.
/// - `-PeepUITestRexPanes YES`: start with "Open Markdown clicked in Rex in a Rex pane" on
///   (`RexSettings`, in memory). Without it a UI-test launch has it off.
/// - `-PeepUITestRexSender YES`: the next document opened is treated as sent by Rex
///   (`DocumentController`), and goes to a stand-in router that opens nothing and succeeds
///   (UI tests never run the real `RexRouter` or Rex).
///
/// UI-test launches (and hosted unit tests) never add to Open Recent (`DocumentController`).
enum UITestHooks {
    #if DEBUG
        /// Launch argument (a `UserDefaults` key) that marks a UI-test launch.
        static let uiTestingKey = "PeepUITesting"
        /// Launch argument (a `UserDefaults` key) with an absolute path to open at launch.
        static let openKey = "PeepUITestOpen"
        /// Launch argument (a `UserDefaults` key) with an absolute path to the custom themes folder.
        static let themesFolderKey = "PeepUITestThemesFolder"
        /// Launch argument (a `UserDefaults` key) with an absolute path to a custom preprocessor.
        static let preprocessorKey = "PeepUITestPreprocessor"
        /// Launch argument with an absolute path to a custom processor (#106).
        static let processorKey = "PeepUITestProcessor"
        /// Launch argument (a `UserDefaults` key) with a delay, in seconds, added to every render.
        static let renderDelayKey = "PeepUITestRenderDelay"
        /// Launch argument (a `UserDefaults` key) with an absolute path to install the CLI in.
        static let commandLineToolFolderKey = "PeepUITestCommandLineToolFolder"
        /// Launch argument (a `UserDefaults` key): YES starts with collapsible sections on.
        static let collapsibleSectionsKey = "PeepUITestCollapsibleSections"
        /// Launch argument (a `UserDefaults` key): YES starts with change highlights on.
        static let changeHighlightsKey = "PeepUITestChangeHighlights"
        /// Launch argument (a `UserDefaults` key): YES starts with scrolling to changes on.
        static let scrollToChangesKey = "PeepUITestScrollToChanges"
        /// Launch argument (a `UserDefaults` key): YES starts with raising windows on change on.
        static let raiseOnChangeKey = "PeepUITestRaiseOnChange"
        /// Launch argument (a `UserDefaults` key): YES starts with Rex clicks opening in panes on.
        static let rexPanesKey = "PeepUITestRexPanes"
        /// Launch argument (a `UserDefaults` key): YES treats the next open as sent by Rex.
        static let rexSenderKey = "PeepUITestRexSender"
    #endif

    /// Whether a UI test launched the app. Always `false` in Release builds.
    static var isUITesting: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: uiTestingKey)
        #else
            false
        #endif
    }

    /// Whether first-run prompts (default-handler offer, onboarding) must stay hidden.
    static var suppressesFirstRunPrompts: Bool {
        isUITesting
    }

    /// Whether links may leave peep: open in the browser or other apps, or reveal in Finder.
    /// UI tests turn this off; the window shows what would have opened instead (#19).
    static var opensLinksOutsideApp: Bool {
        !isUITesting
    }

    /// The documents a UI test asked to open at launch, in order. Always empty in Release builds.
    static var documentsToOpen: [URL] {
        #if DEBUG
            guard isUITesting else {
                return []
            }
            let defaults = UserDefaults.standard
            let paths = defaults.stringArray(forKey: openKey) ?? defaults.string(forKey: openKey).map { [$0] } ?? []
            return paths.filter { $0.hasPrefix("/") }.map { URL(filePath: $0) }
        #else
            []
        #endif
    }

    /// The custom themes folder a UI test asked for, or nil (the real folder outside UI tests,
    /// no custom themes in them; see `CustomThemeLibrary.folderURL`). Always nil in Release.
    static var themesFolder: URL? {
        #if DEBUG
            guard isUITesting, let path = UserDefaults.standard.string(forKey: themesFolderKey), path.hasPrefix("/")
            else {
                return nil
            }
            return URL(filePath: path, directoryHint: .isDirectory)
        #else
            nil
        #endif
    }

    /// The custom preprocessor executable a UI test asked for, or nil. Always nil in Release.
    static var preprocessorExecutable: String? {
        #if DEBUG
            executable(forKey: preprocessorKey)
        #else
            nil
        #endif
    }

    /// The custom processor executable a UI test asked for (#106), or nil. Always nil in Release.
    static var processorExecutable: String? {
        #if DEBUG
            executable(forKey: processorKey)
        #else
            nil
        #endif
    }

    #if DEBUG
        private static func executable(forKey key: String) -> String? {
            guard isUITesting, let path = UserDefaults.standard.string(forKey: key), path.hasPrefix("/") else {
                return nil
            }
            return path
        }
    #endif

    /// The delay a UI test asked to add to every render, or nil. Always nil in Release. Safe to
    /// read off the main actor (`UserDefaults` is thread-safe).
    static var renderDelay: Duration? {
        #if DEBUG
            let seconds = UserDefaults.standard.double(forKey: renderDelayKey)
            guard isUITesting, seconds > 0 else {
                return nil
            }
            return .milliseconds(Int(min(seconds, 30) * 1000))
        #else
            nil
        #endif
    }

    /// The folder a UI test asked the command line tool to be installed in, or nil. Always nil
    /// in Release.
    static var commandLineToolFolder: URL? {
        #if DEBUG
            guard isUITesting, let path = UserDefaults.standard.string(forKey: commandLineToolFolderKey),
                path.hasPrefix("/")
            else {
                return nil
            }
            return URL(filePath: path, directoryHint: .isDirectory)
        #else
            nil
        #endif
    }

    /// Whether a UI test asked for collapsible sections on. Always `false` in Release builds.
    static var enablesCollapsibleSections: Bool {
        #if DEBUG
            isUITesting && UserDefaults.standard.bool(forKey: collapsibleSectionsKey)
        #else
            false
        #endif
    }

    /// Whether a UI test asked for change highlights on. Always `false` in Release builds.
    static var enablesChangeHighlights: Bool {
        #if DEBUG
            isUITesting && UserDefaults.standard.bool(forKey: changeHighlightsKey)
        #else
            false
        #endif
    }

    /// Whether a UI test asked for scrolling to changes on. Always `false` in Release builds.
    static var scrollsToChanges: Bool {
        #if DEBUG
            isUITesting && UserDefaults.standard.bool(forKey: scrollToChangesKey)
        #else
            false
        #endif
    }

    /// Whether a UI test asked for raising windows on change on. Always `false` in Release builds.
    static var raisesWindowOnChange: Bool {
        #if DEBUG
            isUITesting && UserDefaults.standard.bool(forKey: raiseOnChangeKey)
        #else
            false
        #endif
    }

    /// Whether a UI test asked for Rex clicks opening in panes on. Always `false` in Release builds.
    static var opensRexClicksInPanes: Bool {
        #if DEBUG
            isUITesting && UserDefaults.standard.bool(forKey: rexPanesKey)
        #else
            false
        #endif
    }

    /// Whether a UI test asked for the next open to be treated as sent by Rex. Always `false`
    /// in Release builds.
    static var treatsNextOpenAsFromRex: Bool {
        #if DEBUG
            isUITesting && UserDefaults.standard.bool(forKey: rexSenderKey)
        #else
            false
        #endif
    }
}
