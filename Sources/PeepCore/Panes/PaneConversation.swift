import CryptoKit
import Foundation

/// What `peep rex view` and Peep.app agree on beyond the messages (M8): where the app listens,
/// how the client launches it, and the order of a pane's conversation.
///
/// 1. The client connects to `socketURL(home:app:)`. When nothing listens, it launches the app
///    hidden through Launch Services with `launchArguments` and retries for `launchTimeout`.
/// 2. The client sends `open`. The app renders the document into a window it lays over the
///    pane's Rex block (every row but the last), and sends `state` once the page is shown (or
///    `failure`). It sends `overlay` whenever the window starts or stops covering the pane.
/// 3. The client sends `resize` and `theme` as the terminal changes, and a `command` for each
///    key the reader presses (the mouse goes straight to the app's window). `status` comes back
///    for the status line. `queryState` gets `state` for the connection's own pane.
///    `listPanes` gets `panes`, every open pane (a connection may send only that, then close:
///    `peep rex open` finds the pane already showing a file with it).
/// 4. Either side closes the socket to end the pane; the app then closes the pane's window and
///    document.
public enum PaneConversation {
    /// The argument the client launches the app with: the launch is only to serve panes, so the
    /// app shows no Open panel for it.
    public static let launchArguments = ["-PeepPaneLaunch", "YES"]

    /// How long the client waits for a launched app to listen.
    public static let launchTimeout: Duration = .seconds(10)

    /// `~/Library/Application Support/Peep/Panes`: the socket's folder, mode 0700.
    public static func folderURL(home: URL) -> URL {
        home.appending(components: "Library", "Application Support", "Peep", "Panes", directoryHint: .isDirectory)
    }

    /// The socket of the app at `app`: named by a hash of the app's standardized path, so a
    /// Debug and a Release copy each have their own.
    public static func socketURL(home: URL, app: URL) -> URL {
        var path = app.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        let digest = SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return folderURL(home: home).appending(path: "\(digest).sock", directoryHint: .notDirectory)
    }

    /// The most bytes a Unix socket path can have (`sockaddr_un.sun_path`, less the NUL).
    public static let maximumSocketPath = 103
}
