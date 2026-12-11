import Foundation

/// The Swift side of `DocumentBridge.js`'s pane functions (M8): a Rex pane's page stays scrolled
/// to the top and is drawn by page rectangle (`PaneRenderer`). Values are CSS pixels.
extension WebViewCoordinator {
    /// A link's box on the page, with its resolved URL.
    struct PageLinkBox: Equatable {
        var left: Double
        var top: Double
        var width: Double
        var height: Double
        var url: URL
    }

    /// The page's height.
    func pageHeight() async throws -> Double {
        try number(await callBridge("return peep.pageHeight();"))
    }

    /// Scrolls to `top`; returns where the view ended up.
    @discardableResult
    func scroll(toTop top: Double) async throws -> Double {
        try number(await callBridge("return peep.scrollToTop(top);", arguments: ["top": top]))
    }

    /// The view's top; scrolls back to the top of the page.
    func takeScrollTop() async throws -> Double {
        try number(await callBridge("return peep.takeScrollTop();"))
    }

    /// The links whose boxes overlap the page rows `top..<bottom`.
    func linkBoxes(top: Double, bottom: Double) async throws -> [PageLinkBox] {
        let result = try await callBridge(
            "return peep.linkBoxes(top, bottom);", arguments: ["top": top, "bottom": bottom])
        guard let boxes = result as? [[String: Any]] else {
            throw BridgeError.unexpectedResult
        }
        return boxes.compactMap { box in
            guard let left = (box["left"] as? NSNumber)?.doubleValue, let top = (box["top"] as? NSNumber)?.doubleValue,
                let width = (box["width"] as? NSNumber)?.doubleValue,
                let height = (box["height"] as? NSNumber)?.doubleValue,
                let href = box["href"] as? String, let url = URL(string: href),
                [left, top, width, height].allSatisfy(\.isFinite)
            else {
                return nil
            }
            return PageLinkBox(left: left, top: top, width: width, height: height, url: url)
        }
    }

    /// The resolved URL of the link at a page point, if any.
    func link(atLeft left: Double, top: Double) async throws -> URL? {
        let result = try await callBridge("return peep.linkAt(left, top);", arguments: ["left": left, "top": top])
        return (result as? String).flatMap(URL.init(string:))
    }

    private func number(_ value: Any?) throws -> Double {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite else {
            throw BridgeError.unexpectedResult
        }
        return number
    }
}
