import WebKit

/// Builds the configuration every document web view uses. Everything that must be decided
/// before a `WKWebView` exists (preferences, content worlds, user scripts, URL scheme handlers)
/// goes here; WebKit copies the configuration at creation time.
@MainActor
enum WebViewConfiguration {
    /// - Parameter isPane: a Rex pane's web view (M8): its page is drawn as tiles in a terminal,
    ///   so it leaves out the diagram controls.
    static func make(isPane: Bool = false) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        // Page JavaScript is off: document `<script>`s, inline handlers, and `javascript:` URLs
        // never run. App scripts still run, in `AppScripts.world` (see VISION's security model).
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.isElementFullscreenEnabled = false
        for script in isPane ? AppScripts.paneUserScripts : AppScripts.userScripts {
            configuration.userContentController.addUserScript(script)
        }
        // The `peep-doc` scheme handler is per window: `WebViewCoordinator.init` installs it.
        return configuration
    }
}
