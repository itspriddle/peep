import AppKit
import PeepCore

/// The outline sidebar (#24): a sidebar split item beside the document, toggled from the View
/// menu and the status bar, jumping to headings through the scroll bridge and following the
/// reading position that `ScrollPosition.js` reports.
extension DocumentWindowController {
    /// Whether this window shows the outline. Window restoration (#22) can save and set this;
    /// setting it doesn't change the default for new windows (`OutlinePreference`).
    var isOutlineVisible: Bool {
        get { outlineSidebarItem.map { !$0.isCollapsed } ?? wantsOutline }
        set { setOutlineVisible(newValue, animated: false) }
    }

    /// View > Show/Hide Outline and the status bar button. The choice becomes the default for new
    /// windows.
    @objc func toggleOutline(_ sender: Any?) {
        let visible = !isOutlineVisible
        setOutlineVisible(visible, animated: true)
        outlinePreference.showsOutlineInNewWindows = visible
    }

    func setOutlineVisible(_ visible: Bool, animated: Bool) {
        wantsOutline = visible
        statusBar.isOutlineVisible = visible
        if let outlineSidebarItem, outlineSidebarItem.isCollapsed == visible {
            // Showing resizes the pane (recording its width); put back the saved one after.
            let width = visible ? outlineWidth : nil
            if animated {
                NSAnimationContext.runAnimationGroup { _ in
                    outlineSidebarItem.animator().isCollapsed = !visible
                } completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        if let width { self?.applyOutlineWidth(width) }
                    }
                }
            } else {
                outlineSidebarItem.isCollapsed = !visible
                if let width { applyOutlineWidth(width) }
            }
        }
        window?.invalidateRestorableState()
    }

    /// Called from `init`: the outline's link to the web view.
    func installOutline() {
        outlineController.onJump = { [weak self] heading in
            self?.jump(to: heading)
        }
    }

    /// The window's content: the outline sidebar and the document card.
    ///
    /// The outline is a plain split item rather than a sidebar item, which macOS 26 floats as an
    /// inset glass panel: it lies flat on the window's chrome surface, full height, under the
    /// window buttons, beside the card (`DocumentCardViewController`). The divider is invisible
    /// (`ChromeSplitView`) and drags by the card's border (`ChromeSplitViewController`).
    func makeSplitViewController(content: NSViewController) -> NSSplitViewController {
        let splitViewController = ChromeSplitViewController()
        splitViewController.splitView = ChromeSplitView()
        let sidebar = NSSplitViewItem(viewController: outlineController)
        sidebar.minimumThickness = 160
        sidebar.maximumThickness = 420
        sidebar.canCollapse = true
        sidebar.canCollapseFromWindowResize = false
        sidebar.isCollapsed = !wantsOutline
        let card = DocumentCardViewController(content: content)
        documentCard = card
        let document = NSSplitViewItem(viewController: card)
        document.minimumThickness = 480
        splitViewController.splitViewItems = [sidebar, document]
        splitViewController.view.frame.size = window?.contentLayoutRect.size ?? .zero
        outlineSidebarItem = sidebar
        if let outlineWidth {
            applyOutlineWidth(outlineWidth)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(outlineSplitViewDidResize(_:)), name: NSSplitView.didResizeSubviewsNotification,
            object: splitViewController.splitView)
        card.card.title = window?.title ?? ""
        applyWindowChrome()
        return splitViewController
    }

    /// The sidebar was resized (by the reader, or by showing it): remember its width for
    /// window restoration.
    @objc private func outlineSplitViewDidResize(_ notification: Notification) {
        guard let outlineSidebarItem else {
            return
        }
        // Dragging the divider can collapse the sidebar without `setOutlineVisible`.
        statusBar.isOutlineVisible = !outlineSidebarItem.isCollapsed
        guard !outlineSidebarItem.isCollapsed else {
            return
        }
        // The pane's width, which is the divider position `applyOutlineWidth` sets. The sidebar
        // view itself can be inset inside its pane (8 pt on macOS 26), so saving the view's
        // width would shrink the sidebar on every restore.
        guard let width = (notification.object as? NSSplitView)?.arrangedSubviews.first?.frame.width,
            width > 0, width != outlineWidth
        else {
            return
        }
        outlineWidth = width
        window?.invalidateRestorableState()
    }

    /// Sets the sidebar to `width` (clamped to its limits), now if it is shown, else when it is
    /// next shown: a collapsed split item reopens at its view's last width.
    func applyOutlineWidth(_ width: CGFloat) {
        guard let outlineSidebarItem,
            let splitView = (outlineSidebarItem.viewController.parent as? NSSplitViewController)?.splitView
        else {
            outlineWidth = width
            return
        }
        if outlineSidebarItem.isCollapsed {
            // Applied when shown (`setOutlineVisible`): the pane's inset is only known then.
            outlineWidth = min(max(width, outlineSidebarItem.minimumThickness), outlineSidebarItem.maximumThickness)
            return
        }
        // `width` is the pane's (the divider position). The sidebar view can be inset inside its
        // pane (8 pt on macOS 26), and AppKit holds the view to `minimumThickness`, so the
        // narrowest pane is that plus the inset.
        let pane = splitView.arrangedSubviews.first?.frame.width ?? 0
        let inset = max(0, pane - outlineSidebarItem.viewController.view.frame.width)
        let width = min(
            max(width, outlineSidebarItem.minimumThickness + inset), outlineSidebarItem.maximumThickness)
        outlineWidth = width
        splitView.setPosition(width, ofDividerAt: 0)
    }

    /// View > Expand All Headings: every outline entry (#43).
    @objc func expandAllOutlineEntries(_ sender: Any?) {
        outlineController.expandAll()
    }

    /// View > Collapse All Headings: every outline entry (#43).
    @objc func collapseAllOutlineEntries(_ sender: Any?) {
        outlineController.collapseAll()
    }

    /// Scrolls to `heading` by its anchor (`slug`), or by its source line if no element has
    /// that id, then tells the outline where the jump landed.
    func jump(to heading: Heading) {
        Task { [coordinator, outlineController] in
            let found = (try? await coordinator.scroll(toFragment: heading.slug)) ?? false
            if !found, let line = heading.sourceLine {
                try? await coordinator.scroll(toSourceLine: Double(line))
            }
            if let line = try? await coordinator.sectionSourceLine() {
                outlineController.landed(at: line)
            }
        }
    }

    /// The document scrolled (a `ScrollPosition.js` report, at most one per 250 ms while
    /// scrolling, and always one after scrolling stops): move the current section.
    func outlineDocumentDidScroll() {
        Task { await updateOutlinePosition() }
    }

    /// Reads the outline's reading position (`sectionSourceLine()`) and passes it on. Also
    /// called after each (re)display, since source lines may have moved.
    func updateOutlinePosition() async {
        if let line = try? await coordinator.sectionSourceLine() {
            outlineController.scrolled(to: line)
        }
    }
}

// MARK: - Restoration

extension DocumentWindowController {
    /// The restorable-state key for the outline's visibility (a `Bool`), saved by
    /// `DocumentWindow` with the window's own state.
    static let outlineVisibleStateKey = "peepOutlineVisible"

    /// The restorable-state key for the sidebar's width (a `Double`, in points), #43.
    static let outlineWidthStateKey = "peepOutlineWidth"

    func encodeOutlineState(with coder: NSCoder) {
        coder.encode(isOutlineVisible, forKey: Self.outlineVisibleStateKey)
        if let outlineWidth {
            coder.encode(Double(outlineWidth), forKey: Self.outlineWidthStateKey)
        }
    }

    func restoreOutlineState(with coder: NSCoder) {
        if coder.containsValue(forKey: Self.outlineVisibleStateKey) {
            isOutlineVisible = coder.decodeBool(forKey: Self.outlineVisibleStateKey)
        }
        if coder.containsValue(forKey: Self.outlineWidthStateKey),
            let width = Self.validOutlineWidth(coder.decodeDouble(forKey: Self.outlineWidthStateKey))
        {
            applyOutlineWidth(width)
        }
    }

    /// `width` if it is a usable sidebar width, else nil (restorable state is untrusted input);
    /// `applyOutlineWidth(_:)` clamps it to the sidebar's limits.
    nonisolated static func validOutlineWidth(_ width: Double) -> CGFloat? {
        width.isFinite && width > 0 && width < 10_000 ? CGFloat(width) : nil
    }
}

extension DocumentWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleOutline(_:)):
            menuItem.title = isOutlineVisible ? "Hide Outline" : "Show Outline"
            return true
        case #selector(toggleStatusBar(_:)):
            return validateStatusBarItem(menuItem)
        case #selector(togglePinned(_:)):
            return validatePinItem(menuItem)
        case #selector(expandAllOutlineEntries(_:)):
            return isOutlineVisible && outlineController.canExpandAll
        case #selector(collapseAllOutlineEntries(_:)):
            return isOutlineVisible && outlineController.canCollapseAll
        case #selector(zoomInDocument(_:)), #selector(zoomOutDocument(_:)), #selector(resetDocumentZoom(_:)):
            return validateZoomItem(menuItem)
        case #selector(setContentWidth(_:)):
            return validateContentWidthItem(menuItem)
        case #selector(collapseAllSections(_:)), #selector(expandAllSections(_:)):
            return validateSectionsItem(menuItem)
        case #selector(copyMarkdownSource(_:)), #selector(copyAsHTML(_:)):
            return validateCopyItem(menuItem)
        case #selector(performTextFinderAction(_:)), #selector(centerSelectionInVisibleArea(_:)):
            return validateFindItem(menuItem)
        case #selector(selectTheme(_:)):
            return validateThemeItem(menuItem)
        case #selector(useDocumentTheme(_:)):
            return validateDocumentThemeItem(menuItem)
        default:
            return true
        }
    }
}
