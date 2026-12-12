import Foundation

/// The space Rex's window chrome takes around its panes, in points (M8): Rex can't say where a
/// pane is on screen, so this is worked out from its `Workspace.*` preferences (the numbers were
/// measured from Rex's own layout). The reader can correct any of them with Peep's
/// `PeepRexInsets` defaults dictionary (`top`, `left`, `right`, `bottom`, `gap`, `header`,
/// `radius`), applied last.
public struct RexChromeInsets: Sendable, Equatable, Hashable {
    /// The tiled area's edges within the window.
    public var top: Double
    public var left: Double
    public var right: Double
    public var bottom: Double
    /// The space between two tiled panes.
    public var gap: Double
    /// A tiled pane's header, above its body.
    public var header: Double
    /// A tiled pane's corner radius.
    public var radius: Double
    /// The floating area's edges (it reaches the window's bottom) and a floating pane's header.
    public var floatingTop: Double
    public var floatingLeft: Double = 0
    public var floatingRight: Double = 0
    public var floatingHeader: Double = 36
    /// A floating pane's inset from its rectangle, and its corner radius.
    public var floatingInset: Double = 2
    public var floatingRadius: Double = 10

    /// Rex's preferences domain; its keys are `Workspace.<key>` for each of `preferenceKeys`.
    public static let preferencesDomain = "com.superlogical.rex"
    /// The `Workspace.` preferences the insets depend on.
    public static let preferenceKeys = [
        "paneDensity", "paneHeaderVisibility", "showsPaneHeaders", "toolbarBehavior", "tabStyle",
        "sidebarCollapsed", "sidebarWidth", "sidebarPosition",
    ]
    /// Peep's defaults key for the reader's corrections.
    public static let overridesKey = "PeepRexInsets"

    public init(
        top: Double, left: Double, right: Double, bottom: Double, gap: Double, header: Double, radius: Double,
        floatingTop: Double
    ) {
        self.top = top
        self.left = left
        self.right = right
        self.bottom = bottom
        self.gap = gap
        self.header = header
        self.radius = radius
        self.floatingTop = floatingTop
    }

    /// Rex's defaults (comfortable density, headers, toolbar shown, horizontal tabs).
    public static let standard = RexChromeInsets(preferences: [:])

    /// The insets for Rex's preferences (`preferences` keyed without the `Workspace.` prefix;
    /// missing keys take Rex's defaults), corrected by `overrides` (`PeepRexInsets`).
    public init(preferences: [String: Any], overrides: [String: Any] = [:]) {
        let compact = preferences["paneDensity"] as? String == "compact"
        let edge = compact ? 0.0 : 8.0
        self.init(
            top: compact ? 41 : 46, left: edge, right: edge, bottom: edge, gap: compact ? 2 : 8,
            header: compact ? 35 : 36, radius: compact ? 0 : 10, floatingTop: 0)
        floatingTop = top - edge

        let showsHeaders = (preferences["showsPaneHeaders"] as? NSNumber)?.boolValue ?? true
        let headers = preferences["paneHeaderVisibility"] as? String ?? (showsHeaders ? "always" : "never")
        if headers != "always" {
            header = 0
            floatingHeader = 0
        }

        let vertical = preferences["tabStyle"] as? String == "vertical"
        let toolbar = preferences["toolbarBehavior"] as? String ?? "alwaysShow"
        if vertical {
            top = edge
            floatingTop = 38
            let collapsed = (preferences["sidebarCollapsed"] as? NSNumber)?.boolValue ?? false
            if !collapsed {
                let width = (preferences["sidebarWidth"] as? NSNumber)?.doubleValue ?? 0
                if preferences["sidebarPosition"] as? String == "right" {
                    right = width
                    floatingRight = width
                } else {
                    left = width
                    floatingLeft = width
                    floatingTop = 0
                }
            }
        } else if toolbar != "alwaysShow" {
            top = edge
            floatingTop = 0
        }

        apply(overrides)
    }

    private mutating func apply(_ overrides: [String: Any]) {
        let fields: [(String, WritableKeyPath<RexChromeInsets, Double>)] = [
            ("top", \.top), ("left", \.left), ("right", \.right), ("bottom", \.bottom), ("gap", \.gap),
            ("header", \.header), ("radius", \.radius),
        ]
        for (key, path) in fields {
            if let number = overrides[key] as? NSNumber, number.doubleValue.isFinite {
                self[keyPath: path] = number.doubleValue
            }
        }
    }
}
