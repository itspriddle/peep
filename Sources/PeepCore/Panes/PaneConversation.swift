import CryptoKit
import Foundation

/// What `peep rex view` and Peep.app agree on beyond the messages (M8, #132, #133): where the
/// app listens, how the client launches it, and the order of a pane's conversation.
///
/// 1. The client connects to `socketURL(home:app:)`. When nothing listens, it launches the app
///    hidden through Launch Services with `launchArguments` and retries for `launchTimeout`.
/// 2. The client sends `open`, and the app answers `document` once the page is laid out (or
///    `failure`). Every later re-render (live reload, Settings, `resize`, `theme`, zoom, find, a
///    followed link, back or forward, an anchor) sends a new `document` with a higher
///    generation and the `top` to scroll to; tiles of older generations are stale.
/// 3. The client asks for the tiles it needs, one `requestTiles` per tile: `top` a multiple of
///    `tileHeight`, `bottom` `top + tileHeight` or the page's height. The app answers each with
///    one `tile` of that generation, or nothing if the generation is stale.
/// 4. Clicks, commands, and `theme` go to the app at any time; `status` comes back for the
///    status line. `queryState` gets `state` (a connection may send only that, then close:
///    `peep rex open` asks each pane what it shows).
/// 5. Either side closes the socket to end the pane; the app then closes the pane's document
///    and unlinks any tile memory the terminal hasn't taken.
public enum PaneConversation {
    /// Tile height in pixels.
    public static let tileHeight = 1024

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
