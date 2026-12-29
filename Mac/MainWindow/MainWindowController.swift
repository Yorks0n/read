//
//  MainWindowController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 8/1/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import os
import UserNotifications
import Articles
import Account
import RSCore

enum TimelineSourceMode {
	case regular, search
}

enum MainWindowLayoutMode: Equatable {
	case management
	case reading
	case focus
}

final class MainWindowController: NSWindowController, NSUserInterfaceValidations {
	static private let logger = Logger(subsystem: Logger.nnwSubsystem, category: "MainWindowController")

    private var activityManager = ActivityManager()

	private var isShowingExtractedArticle = false
	private var articleExtractor: ArticleExtractor?
	private var sharingServicePickerDelegate: SharingServicePickerDelegate?

	private let windowAutosaveName = NSWindow.FrameAutosaveName("MainWindow")
	private static let mainWindowWidthsStateKey = "mainWindowWidthsStateKey"

	private var currentFeedOrFolder: AnyObject? {
		// Nil for none or multiple selection.
		guard let selectedObjects = selectedObjectsInSidebar(), selectedObjects.count == 1 else {
			return nil
		}
		return selectedObjects.first
	}

	private var shareToolbarItem: NSToolbarItem? {
		return window?.toolbar?.existingItem(withIdentifier: .share)
	}

	private static let detailViewMinimumWidth = 440
	private static let detailViewMinimumHeight: CGFloat = 200
	private static let timelineMinimumWidth: CGFloat = 270
	private static let timelineMinimumHeight: CGFloat = 120
	// Traffic lights + toggle sidebar button + macOS title/subtitle reservation + margins.
	private static let collapsedSidebarToolbarBaseWidth: CGFloat = 248
	private static let toolbarItemApproximateWidth: CGFloat = 44
	// Used for the timeline when column layout has no saved height.
	private static let defaultColumnLayoutTimelineHeightFraction: CGFloat = 0.4
	private static let sidebarHoldingPriority: Float = 260
	private static let timelineHoldingPriority: Float = 255
	private static let toolbarIdentifier = "RillinkMainWindowToolbarV1"
	private var layoutMode: MainWindowLayoutMode = .management
	private var layoutModeBeforeFocus: MainWindowLayoutMode = .reading
	private var readingGeometryBeforeFocus: (sidebarWidth: CGFloat?, readerDividerPosition: CGFloat)?
	private var layoutTransitionID: UUID?
	private lazy var magicPlusOverlayView = MagicPlusOverlayView()
	private lazy var quickFindWindowController = QuickFindWindowController()
	private var keyEventMonitor: Any?
	private var splitViewController: NSSplitViewController?
	// Column layout only: the vertical split holding the timeline above the article view.
	private var contentSplitViewController: NSSplitViewController?
	private var sidebarCollapseObservation: NSKeyValueObservation?
	private var lastExpandedTimelineWidth: CGFloat?
	private var timelineWidthBeforeSidebarCollapse: CGFloat?
	private var isUpdatingTimelineMinimumThickness = false
	private var relocatedSidebarToolbarItemIdentifiers = [NSToolbarItem.Identifier]()
	private var isRelocatingSidebarToolbarItems = false
	private var isSearchFieldExpanded = false
	private var timelineLayout = AppDefaults.timelineLayout
	// Geometry for the layout that isn’t showing, so a round trip through the other layout keeps it.
	private var rememberedStandardLayoutWidths = [Int]()
	private var rememberedColumnLayoutTimelineHeight = 0
	private var sidebarViewController: SidebarViewController?
	private var timelineContainerViewController: TimelineContainerViewController?
	private var detailViewController: DetailViewController?
	private var currentSearchField: NSSearchField?
	private var searchString: String?
	private var lastSentSearchString: String?
	private var timelineSourceMode: TimelineSourceMode = .regular {
		didSet {
			timelineContainerViewController?.showTimeline(for: timelineSourceMode)
			detailViewController?.showDetail(for: timelineSourceMode)
			updateStatusBarLink()
		}
	}
	private var searchSmartFeed: SmartFeed?
	private var restoreArticleWindowScrollY: CGFloat?
	// Holds the split view controller and the status bar.
	private let mainWindowContentViewController = MainWindowContentViewController()
	private var mouseoverLink: String? {
		didSet {
			updateStatusBarLink()
		}
	}

	// MARK: - NSWindowController

	convenience init() {
		self.init(windowNibName: "MainWindow")
	}

	override func windowDidLoad() {
		super.windowDidLoad()

		if let window = window {
			let point = NSPoint(x: 128, y: 64)
			let size = NSSize(width: 1320, height: 860)
			let minSize = NSSize(width: 720, height: 560)
			window.setPointAndSizeAdjustingForScreen(point: point, size: size, minimumSize: minSize)
			window.titleVisibility = .hidden
			window.titlebarAppearsTransparent = true
			window.backgroundColor = DesignTokens.Colors.surfaceCanvas
		}

		// The three panes live for the window’s life. Switching layout rebuilds only the split views around them.
		let sidebarViewController = SidebarViewController()
		sidebarViewController.delegate = self
		sidebarViewController.onRequestAddSubscription = { [weak self] in
			self?.magicPlusOverlayView.toggleMenu()
		}
		sidebarViewController.onRequestToggleSidebar = { [weak self] in
			self?.toggleSidebarPane(self)
		}
		sidebarViewController.view.translatesAutoresizingMaskIntoConstraints = false
		sidebarViewController.view.widthAnchor.constraint(greaterThanOrEqualToConstant: DesignTokens.Layout.sidebarMinWidth).isActive = true
		self.sidebarViewController = sidebarViewController

		let timelineContainerViewController = TimelineContainerViewController()
		timelineContainerViewController.delegate = self
		timelineContainerViewController.onRequestToggleSidebar = { [weak self] in
			self?.toggleSidebarPane(self)
		}
		self.timelineContainerViewController = timelineContainerViewController

		let detailViewController = DetailViewController()
		detailViewController.delegate = self
		self.detailViewController = detailViewController

		mainWindowContentViewController.statusBarView.delegate = self
		updateStatusBarVisibility()

		installSplitViewController(for: timelineLayout)
		configureQuickFind()
		applyLayoutMode(.management, animated: false)

		sharingServicePickerDelegate = SharingServicePickerDelegate(self.window)

		NotificationCenter.default.addObserver(self, selector: #selector(handleUserDefaultsDidChange(_:)), name: UserDefaults.didChangeNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(refreshProgressDidChange(_:)), name: .AccountRefreshDidBegin, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(refreshProgressDidChange(_:)), name: .AccountRefreshDidFinish, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(refreshProgressDidChange(_:)), name: .progressInfoDidChange, object: CombinedRefreshProgress.shared)

		NotificationCenter.default.addObserver(self, selector: #selector(unreadCountDidChange(_:)), name: .UnreadCountDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleUnreadCountDisplaySettingDidChange(_:)), name: .unreadCountDisplaySettingDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(displayNameDidChange(_:)), name: .DisplayNameDidChange, object: nil)

		NotificationCenter.default.addObserver(self, selector: #selector(articleThemeNamesDidChangeNotification(_:)), name: .ArticleThemeNamesDidChangeNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(currentArticleThemeDidChangeNotification(_:)), name: .CurrentArticleThemeDidChangeNotification, object: nil)

		DispatchQueue.main.async {
			self.updateWindowTitle()
		}

	}

	// MARK: - API

	func selectedObjectsInSidebar() -> [AnyObject]? {
		return sidebarViewController?.selectedObjects
	}

	func selectedContainerInSidebar() -> Container? {
		sidebarViewController?.selectedContainer
	}

	func selectFeedInSidebar(_ feed: Feed) {
		sidebarViewController?.selectFeed(feed)
	}

	func handle(_ response: UNNotificationResponse) {
		let userInfo = response.notification.request.content.userInfo
		guard let articlePathUserInfo = userInfo[UserInfoKey.articlePath] as? [AnyHashable: Any] else { return }
		sidebarViewController?.deepLinkRevealAndSelect(for: articlePathUserInfo)
		currentTimelineViewController?.goToDeepLink(for: articlePathUserInfo)
	}

	func handle(_ activity: NSUserActivity) {
		guard let userInfo = activity.userInfo else { return }
		guard let articlePathUserInfo = userInfo[UserInfoKey.articlePath] as? [AnyHashable: Any] else { return }
		sidebarViewController?.deepLinkRevealAndSelect(for: articlePathUserInfo)
		currentTimelineViewController?.goToDeepLink(for: articlePathUserInfo)
	}

	func saveStateToUserDefaults() {
		let state = savableState()
		Self.logger.debug("MainWindowController: Saving state to UserDefaults: \(state)")
		let data = try? NSKeyedArchiver.archivedData(withRootObject: state, requiringSecureCoding: true)
		AppDefaults.secureWindowState = data
		// Don't save the frame in full screen — it would replace the saved windowed frame with the screen's frame.
		if let window, !window.styleMask.contains(.fullScreen) {
			window.saveFrame(usingName: windowAutosaveName)
		}
	}

	func restoreStateFromUserDefaults() {
		if let data = AppDefaults.secureWindowState,
		   let state = try? MainWindowState.decode(from: data) {
			Self.logger.debug("MainWindowController: restoring state from UserDefaults: \(state)")
			window?.setFrameUsingName(windowAutosaveName, force: true)
			restoreState(from: state)
		} else if let state = AppDefaults.legacyWindowState {
			// Migrate from previous window state data. Delete data when finished.
			window?.setFrameUsingName(windowAutosaveName, force: true)
			restoreLegacyState(from: state)
			AppDefaults.deleteLegacyWindowState()
		}
	}

	// MARK: - Notifications

	@objc nonisolated func handleUserDefaultsDidChange(_ note: Notification) {
		Task { @MainActor in
			self.userDefaultsDidChange()
		}
	}

	private func userDefaultsDidChange() {
		let layout = AppDefaults.timelineLayout
		if layout != timelineLayout {
			installSplitViewController(for: layout)
		}
		updateStatusBarVisibility()
	}

	@objc func refreshProgressDidChange(_ note: Notification) {
		CoalescingQueue.standard.add(self, #selector(makeToolbarValidate))
	}

	@objc func unreadCountDidChange(_ note: Notification) {
		CoalescingQueue.standard.add(self, #selector(coalescedUpdateWindowTitle))
	}

	@objc func handleUnreadCountDisplaySettingDidChange(_ notification: Notification) {
		updateWindowTitle()
	}

	@objc func coalescedUpdateWindowTitle() {
		updateWindowTitle()
	}

	@objc func displayNameDidChange(_ note: Notification) {
		updateWindowTitleIfNecessary(note.object)
	}

	@objc func articleThemeNamesDidChangeNotification(_ note: Notification) {
		updateArticleThemeMenu()
	}

	@objc func currentArticleThemeDidChangeNotification(_ note: Notification) {
		updateArticleThemeMenu()
	}

	private func updateWindowTitleIfNecessary(_ noteObject: Any?) {

		if let folder = currentFeedOrFolder as? Folder, let noteObject = noteObject as? Folder {
			if folder == noteObject {
				updateWindowTitle()
				return
			}
		}

		if let feed = currentFeedOrFolder as? Feed, let noteObject = noteObject as? Feed {
			if feed == noteObject {
				updateWindowTitle()
				return
			}
		}

		// If we don't recognize the changed object, we will test it for identity instead
		// of equality.  This works well for us if the window title is displaying a
		// PsuedoFeed object.
		if let currentObject = currentFeedOrFolder, let noteObject = noteObject {
			if currentObject === noteObject as AnyObject {
				updateWindowTitle()
			}
		}

	}

	// MARK: - Toolbar

	@objc func makeToolbarValidate() {

		window?.toolbar?.validateVisibleItems()
	}

	// MARK: - NSUserInterfaceValidations

	public func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {

		if item.action == #selector(copyArticleURL(_:)) {
			return canCopyArticleURL()
		}

		if item.action == #selector(copyExternalURL(_:)) {
			return canCopyExternalURL()
		}

		if item.action == #selector(openArticleInBrowser(_:)) {
			if let item = item as? NSMenuItem, item.keyEquivalentModifierMask.contains(.shift) {
				item.title = Browser.titleForOpenInBrowserInverted
			}

			return currentLink != nil
		}

		if item.action == #selector(nextUnread(_:)) {
			return canGoToNextUnread(wrappingToTop: true)
		}

		if item.action == #selector(markAllAsRead(_:)) {
			return canMarkAllAsRead()
		}

		if item.action == #selector(toggleRead(_:)) {
			return validateToggleRead(item)
		}

		if item.action == #selector(toggleStarred(_:)) {
			return validateToggleStarred(item)
		}

		if item.action == #selector(markAboveArticlesAsRead(_:)) {
			return canMarkAboveArticlesAsRead()
		}

		if item.action == #selector(markBelowArticlesAsRead(_:)) {
			return canMarkBelowArticlesAsRead()
		}

		if item.action == #selector(moveSelectedArticlesToTrash(_:)) {
			return selectedArticles?.contains(where: \.canMoveToTrash) ?? false
		}

		if item.action == #selector(toggleArticleExtractor(_:)) {
			return validateToggleArticleExtractor(item)
		}

		if item.action == #selector(toolbarShowShareMenu(_:)) {
			return canShowShareMenu()
		}

		if item.action == #selector(moveFocusToSearchField(_:)) {
			return window?.toolbar?.existingItem(withIdentifier: .search) != nil
		}

		if item.action == #selector(cleanUp(_:)) {
			return validateCleanUp(item)
		}

		if item.action == #selector(toggleReadFeedsFilter(_:)) {
			return validateToggleReadFeeds(item)
		}

		if item.action == #selector(toggleReadArticlesFilter(_:)) {
			return validateToggleReadArticles(item)
		}

		if item.action == #selector(sortArticlesByField(_:)) {
			return validateSortArticlesByField(item)
		}

		if item.action == #selector(sortArticlesAscending(_:)) {
			return validateSortDirection(item, direction: .orderedAscending)
		}

		if item.action == #selector(sortArticlesDescending(_:)) {
			return validateSortDirection(item, direction: .orderedDescending)
		}

		if let isShown = SidebarViewController.smartFeedIsShown(forGoToAction: item.action) {
			return isShown
		}

		return true
	}

	// MARK: - Actions

	@IBAction func scrollOrGoToNextUnread(_ sender: Any?) {
		guard let detailViewController else {
			return
		}
		Task { @MainActor in
			let canScroll = await detailViewController.canScrollDown()
			NSCursor.setHiddenUntilMouseMoves(true)
			if canScroll {
				detailViewController.scrollPageDown(sender)
			} else {
				nextUnread(sender)
			}
		}
	}

	@IBAction func scrollUp(_ sender: Any?) {
		guard let detailViewController else {
			return
		}
		Task { @MainActor in
			let canScroll = await detailViewController.canScrollUp()
			if canScroll {
				NSCursor.setHiddenUntilMouseMoves(true)
				detailViewController.scrollPageUp(sender)
			}
		}
	}

	@IBAction func copyArticleURL(_ sender: Any?) {
		guard let articles = selectedArticles else {
			assertionFailure("Expected selectedArticles to be non-nil")
			return
		}
		let links = articles.compactMap { $0.preferredLink }
		if links.isEmpty {
			assertionFailure("Expected at least one link")
			return
		}

		URLPasteboardWriter.write(urlStrings: links, to: .general)
	}

	@IBAction func copyExternalURL(_ sender: Any?) {
		guard let articles = selectedArticles else {
			assertionFailure("Expected selectedArticles to be non-nil")
			return
		}
		let links = articles.compactMap { $0.externalLink }
		if links.isEmpty {
			assertionFailure("Expected at least one link")
			return
		}

		URLPasteboardWriter.write(urlStrings: links, to: .general)
	}

	@IBAction func openArticleInBrowser(_ sender: Any?) {
		if let link = currentLink {
			Browser.open(link, invertPreference: NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false)
		}
	}

	@IBAction func openInBrowser(_ sender: Any?) {
		if AppDefaults.openInBrowserInBackground {
			window?.makeKeyAndOrderFront(self)
		}
		openArticleInBrowser(sender)
	}

	@objc func openInAppBrowser(_ sender: Any?) {
		// There is no In-App Browser for mac - so we use safari
		openArticleInBrowser(sender)
	}

	@IBAction func openInBrowserUsingOppositeOfSettings(_ sender: Any?) {
		if !AppDefaults.openInBrowserInBackground {
			window?.makeKeyAndOrderFront(self)
		}
		if let link = currentLink {
			Browser.open(link, inBackground: !AppDefaults.openInBrowserInBackground)
		}
	}

	@IBAction func nextUnread(_ sender: Any?) {
		guard let timelineViewController = currentTimelineViewController, let sidebarViewController = sidebarViewController else {
			return
		}

		// Flush coalesced unread-count updates so folder counts are current.
		CoalescingQueue.standard.performCallsImmediately()

		NSCursor.setHiddenUntilMouseMoves(true)

		// TODO: handle search mode
		if timelineViewController.canGoToNextUnread(wrappingToTop: false) {
			goToNextUnreadInTimeline(wrappingToTop: false)
		} else if sidebarViewController.canGoToNextUnread(wrappingToTop: true) {
			sidebarViewController.goToNextUnread(wrappingToTop: true)

			// If we ended up on the same timelineViewController, we may need to wrap
			// around to the top of its contents.
			if timelineViewController.canGoToNextUnread(wrappingToTop: true) {
				goToNextUnreadInTimeline(wrappingToTop: true)
			}
		}
	}

	@IBAction func markAllAsRead(_ sender: Any?) {
		currentTimelineViewController?.markAllAsRead()
	}

	@IBAction func toggleRead(_ sender: Any?) {
		currentTimelineViewController?.toggleReadStatusForSelectedArticles()
	}

	@IBAction func markRead(_ sender: Any?) {
		currentTimelineViewController?.markSelectedArticlesAsRead(sender)
	}

	@IBAction func markUnread(_ sender: Any?) {
		currentTimelineViewController?.markSelectedArticlesAsUnread(sender)
	}

	@IBAction func moveSelectedArticlesToTrash(_ sender: Any?) {
		guard let articles = selectedArticles?.filter(\.canMoveToTrash), !articles.isEmpty else {
			return
		}
		Task { @MainActor in
			do {
				try await TrashRetentionManager.shared.moveToTrash(articles)
			} catch {
				NSApplication.shared.presentError(error)
			}
		}
	}

	@IBAction func toggleStarred(_ sender: Any?) {
		currentTimelineViewController?.toggleStarredStatusForSelectedArticles()
		if !Motion.reduceMotion, let button = sender as? NSButton {
			button.wantsLayer = true
			if let layer = button.layer {
				let centerX = layer.bounds.midX
				let centerY = layer.bounds.midY
				func centeredScale(_ scale: CGFloat) -> CATransform3D {
					var transform = CATransform3DMakeTranslation(centerX, centerY, 0)
					transform = CATransform3DScale(transform, scale, scale, 1)
					transform = CATransform3DTranslate(transform, -centerX, -centerY, 0)
					return transform
				}
				let animation = CAKeyframeAnimation(keyPath: "transform")
				animation.values = [
					CATransform3DIdentity,
					centeredScale(0.86),
					centeredScale(1.12),
					CATransform3DIdentity
				]
				animation.keyTimes = [0.0, 0.25, 0.65, 1.0]
				animation.duration = Motion.standard
				animation.timingFunction = Motion.easeOut
				animation.isRemovedOnCompletion = true
				layer.add(animation, forKey: "nnw.star.pop")
			}
		}
	}

	@IBAction func toggleArticleExtractor(_ sender: Any?) {

		guard let currentLink = currentLink, let article = oneSelectedArticle else {
			return
		}

		defer {
			makeToolbarValidate()
		}

		if articleExtractor?.state == .failedToParse {
			startArticleExtractorForCurrentLink()
			return
		}

		guard articleExtractor?.state != .processing else {
			articleExtractor?.cancel()
			articleExtractor = nil
			isShowingExtractedArticle = false
			detailViewController?.setExtracting(false)
			detailViewController?.setState(DetailState.article(article, nil), mode: timelineSourceMode)
			return
		}

		guard !isShowingExtractedArticle else {
			isShowingExtractedArticle = false
			detailViewController?.setState(DetailState.article(article, nil), mode: timelineSourceMode)
			return
		}

		if let articleExtractor = articleExtractor, let extractedArticle = articleExtractor.article {
			if currentLink == articleExtractor.articleLink {
				isShowingExtractedArticle = true
				let detailState = DetailState.extracted(article, extractedArticle, nil)
				detailViewController?.setState(detailState, mode: timelineSourceMode)
			}
		} else {
			startArticleExtractorForCurrentLink()
		}

	}

	@IBAction func markAllAsReadAndGoToNextUnread(_ sender: Any?) {
		currentTimelineViewController?.markAllAsRead {
			self.nextUnread(sender)
		}
	}

	@IBAction func markUnreadAndGoToNextUnread(_ sender: Any?) {
		markUnread(sender)
		nextUnread(sender)
	}

	@IBAction func markReadAndGoToNextUnread(_ sender: Any?) {
		markUnread(sender)
		nextUnread(sender)
	}

	@IBAction func markOlderArticlesAsRead(_ sender: Any?) {
		currentTimelineViewController?.markOlderArticlesRead()
	}

	@IBAction func markAboveArticlesAsRead(_ sender: Any?) {
		currentTimelineViewController?.markAboveArticlesRead()
	}

	@IBAction func markBelowArticlesAsRead(_ sender: Any?) {
		currentTimelineViewController?.markBelowArticlesRead()
	}

	@IBAction func navigateToTimeline(_ sender: Any?) {
		currentTimelineViewController?.focus()
	}

	@IBAction func navigateToSidebar(_ sender: Any?) {
		sidebarViewController?.focus()
	}

	@IBAction func navigateToDetail(_ sender: Any?) {
		detailViewController?.focus()
	}

	@IBAction func goToPreviousSubscription(_ sender: Any?) {
		sidebarViewController?.outlineView.selectPreviousRow(sender)
	}

	@IBAction func goToNextSubscription(_ sender: Any?) {
		sidebarViewController?.outlineView.selectNextRow(sender)
	}

	@IBAction func gotoInbox(_ sender: Any?) {
		sidebarViewController?.gotoInbox(sender)
	}

	@IBAction func gotoNewsletter(_ sender: Any?) {
		sidebarViewController?.gotoNewsletter(sender)
	}

	@IBAction func gotoToday(_ sender: Any?) {
		sidebarViewController?.gotoInbox(sender)
	}

	@IBAction func gotoAllUnread(_ sender: Any?) {
		sidebarViewController?.gotoAllUnread(sender)
	}

	@IBAction func gotoAllArticles(_ sender: Any?) {
		sidebarViewController?.gotoAllArticles(sender)
	}

	@IBAction func gotoStarred(_ sender: Any?) {
		sidebarViewController?.gotoStarred(sender)
	}

	@IBAction func gotoTrash(_ sender: Any?) {
		sidebarViewController?.gotoTrash(sender)
	}

	@IBAction func enterManagementMode(_ sender: Any?) {
		if layoutMode == .focus {
			applyLayoutMode(.reading, animated: true)
		} else {
			applyLayoutMode(.management, animated: true)
		}
	}

	@IBAction func enterReadingMode(_ sender: Any?) {
		applyLayoutMode(.reading, animated: true)
		detailViewController?.focus()
	}

	@IBAction func toggleFocusMode(_ sender: Any?) {
		if layoutMode == .focus {
			applyLayoutMode(layoutModeBeforeFocus, animated: true)
		} else {
			layoutModeBeforeFocus = (layoutMode == .management && oneSelectedArticle == nil) ? .management : .reading
			applyLayoutMode(.focus, animated: true)
		}
	}

	@IBAction func toggleMagicPlus(_ sender: Any?) {
		if layoutMode == .focus {
			applyLayoutMode(.reading, animated: true) { [weak self] in
				self?.magicPlusOverlayView.toggleMenu()
			}
			return
		}
		magicPlusOverlayView.toggleMenu()
	}

	@IBAction func showQuickFind(_ sender: Any?) {
		guard let window else {
			return
		}
		quickFindWindowController.toggle(relativeTo: window, searchButton: timelineContainerViewController?.quickFindButton)
	}

	@IBAction func showInReaderFind(_ sender: Any?) {
		if layoutMode == .management && oneSelectedArticle != nil {
			applyLayoutMode(.reading, animated: true)
		}
		detailViewController?.showFindBar()
	}

	@IBAction func toolbarShowShareMenu(_ sender: Any?) {
		guard let selectedArticles = selectedArticles, !selectedArticles.isEmpty else {
			assertionFailure("Expected toolbarShowShareMenu to be called only when there are selected articles.")
			return
		}
		guard let shareToolbarItem = shareToolbarItem else {
			assertionFailure("Expected toolbarShowShareMenu to be called only by the Share item in the toolbar.")
			return
		}
		// In the toolbar's Text Only mode or overflow menu the item's view isn't on-window, so anchor the picker to the window instead.
		let anchorView: NSView
		let anchorRect: NSRect
		if let view = shareToolbarItem.view, view.window != nil {
			anchorView = view
			anchorRect = view.bounds
		} else if let contentView = window?.contentView {
			anchorView = contentView
			anchorRect = NSRect(x: contentView.frame.width / 2.0, y: contentView.frame.height - 4, width: 1, height: 1)
		} else {
			return
		}

		let sortedArticles = selectedArticles.sortedByDate(.orderedAscending)
		let items = sortedArticles.map { ArticlePasteboardWriter(article: $0) }

		detailViewController?.fetchSelectedHTML { selectedHTML in
			self.sharingServicePickerDelegate?.selectedHTML = selectedHTML
			let sharingServicePicker = NSSharingServicePicker(items: items)
			sharingServicePicker.delegate = self.sharingServicePickerDelegate
			sharingServicePicker.show(relativeTo: anchorRect, of: anchorView, preferredEdge: .minY)
		}
	}

	@IBAction func moveFocusToSearchField(_ sender: Any?) {
		// The search field lives in the toolbar — show it if hidden.
		// <https://github.com/Ranchero-Software/NetNewsWire/issues/4896>
		if let toolbar = window?.toolbar, !toolbar.isVisible {
			toolbar.isVisible = true
		}
		if !isSearchFieldExpanded {
			setSearchFieldExpanded(true)
		}
		if let searchItem = window?.toolbar?.existingItem(withIdentifier: .search) as? NSSearchToolbarItem {
			searchItem.beginSearchInteraction()
			window?.makeFirstResponder(searchItem.searchField)
		} else if let searchField = currentSearchField {
			window?.makeFirstResponder(searchField)
		}
	}

	@IBAction func cleanUp(_ sender: Any?) {
		timelineContainerViewController?.cleanUp()
	}

	@IBAction func toggleReadFeedsFilter(_ sender: Any?) {
		sidebarViewController?.toggleReadFilter()
	}

	@IBAction func toggleReadArticlesFilter(_ sender: Any?) {
		timelineContainerViewController?.toggleReadFilter()
	}

	@IBAction func sortArticlesByField(_ sender: NSMenuItem) {
		// The menu item’s identifier is the ArticleSortKey raw value.
		guard let identifier = sender.identifier, let key = ArticleSortKey(rawValue: identifier.rawValue) else {
			return
		}
		timelineContainerViewController?.sortBy(key: key)
	}

	@IBAction func sortArticlesAscending(_ sender: Any?) {
		timelineContainerViewController?.setSortDirection(.orderedAscending)
	}

	@IBAction func sortArticlesDescending(_ sender: Any?) {
		timelineContainerViewController?.setSortDirection(.orderedDescending)
	}

	@objc func selectArticleTheme(_ menuItem: NSMenuItem) {
		ArticleThemesManager.shared.currentThemeName = menuItem.title
	}
}

// MARK: NSWindowDelegate

extension MainWindowController: NSWindowDelegate {

	func window(_ window: NSWindow, willEncodeRestorableState coder: NSCoder) {
		let state = savableState()
		Self.logger.debug("MainWindowController: willEncodeRestorableState: \(state)")
		coder.encode(state, forKey: UserInfoKey.windowState)
	}

	func window(_ window: NSWindow, didDecodeRestorableState coder: NSCoder) {
		guard let state = coder.decodeObject(of: MainWindowState.self, forKey: UserInfoKey.windowState) else {
			Self.logger.debug("MainWindowController: failed to decode restorable state")
			return
		}
		Self.logger.debug("MainWindowController: didDecodeRestorableState: \(state)")
		restoreState(from: state)
	}

	func windowDidBecomeKey(_ notification: Notification) {
		installKeyboardMonitor()
	}

	func windowWillClose(_ notification: Notification) {
		Self.logger.debug("MainWindowController: windowWillClose")
		if let monitor = keyEventMonitor {
			NSEvent.removeMonitor(monitor)
			keyEventMonitor = nil
		}
		quickFindWindowController.dismiss()
		detailViewController?.stopMediaPlayback()
		appDelegate.removeMainWindow(self)
	}
}

// MARK: - SidebarDelegate

extension MainWindowController: SidebarDelegate {

	func sidebarSelectionDidChange(_: SidebarViewController, selectedObjects: [AnyObject]?) {
		// Don’t update the timeline if it already has those objects.
		let representedObjectsAreTheSame = timelineContainerViewController?.regularTimelineViewControllerHasRepresentedObjects(selectedObjects) ?? false
		if !representedObjectsAreTheSame {
			timelineContainerViewController?.setRepresentedObjects(selectedObjects, mode: .regular)
			forceSearchToEnd()
		}
		updateWindowTitle()
		NotificationCenter.default.post(name: .InspectableObjectsDidChange, object: nil)
	}

	func unreadCount(for representedObject: AnyObject) -> Int {
		guard let timelineViewController = regularTimelineViewController else {
			return 0
		}
		guard timelineViewController.representsThisObjectOnly(representedObject) else {
			return 0
		}
		return timelineViewController.unreadCount
	}

	func sidebarInvalidatedRestorationState(_: SidebarViewController) {
		Self.logger.debug("MainWindowController: sidebarInvalidatedRestorationState")
		invalidateRestorableState()
	}
}

// MARK: - TimelineContainerViewControllerDelegate

extension MainWindowController: TimelineContainerViewControllerDelegate {

	func timelineSelectionDidChange(_: TimelineContainerViewController, articles: [Article]?, mode: TimelineSourceMode) {
		activityManager.invalidateReading()

		articleExtractor?.cancel()
		articleExtractor = nil
		isShowingExtractedArticle = false
		detailViewController?.setExtracting(false)
		makeToolbarValidate()

		let detailState: DetailState
		if let articles = articles {
			if articles.count == 1 {
				activityManager.reading(feed: nil, article: articles.first)
				detailState = .article(articles.first!, restoreArticleWindowScrollY)
				if articles.first?.feed?.readerViewAlwaysEnabled == true {
					startArticleExtractorForCurrentLink()
				} else {
					restoreArticleWindowScrollY = nil
				}
			} else {
				detailState = .multipleSelection
			}
		} else {
			detailState = .noSelection
		}

		detailViewController?.setState(detailState, mode: mode)
		updateStatusBarLink()
	}

	func timelineRequestedFeedSelection(_: TimelineContainerViewController, feed: Feed) {
		sidebarViewController?.selectFeed(feed)
	}

	func timelineInvalidatedRestorationState(_: TimelineContainerViewController) {
		invalidateRestorableState()
	}

	func timelineDidActivateArticle(_: TimelineContainerViewController, article: Article) {
		if layoutMode == .management {
			applyLayoutMode(.reading, animated: true)
		}
		makeTimelineViewFirstResponder()
	}

	func timelineReadFilterDidChange(_: TimelineContainerViewController, isFiltered: Bool) {
		sidebarViewController?.setReadFilterLinked(isFiltered)
		makeToolbarValidate()
	}

	func timelineRequestedQuickFind(_: TimelineContainerViewController) {
		showQuickFind(self)
	}

}

// MARK: - NSSearchFieldDelegate

extension MainWindowController: NSSearchFieldDelegate {

	func searchFieldDidStartSearching(_ sender: NSSearchField) {
		startSearchingIfNeeded()
	}

	func searchFieldDidEndSearching(_ sender: NSSearchField) {
		stopSearchingIfNeeded()
		if sender.stringValue.isEmpty {
			DispatchQueue.main.async { [weak self] in
				guard let self, self.currentSearchField?.stringValue.isEmpty ?? true else {
					return
				}
				self.setSearchFieldExpanded(false)
			}
		}
	}

	func controlTextDidEndEditing(_ obj: Notification) {
		guard let searchField = obj.object as? NSSearchField, searchField === currentSearchField else {
			return
		}
		if searchField.stringValue.isEmpty {
			stopSearchingIfNeeded()
			DispatchQueue.main.async { [weak self] in
				guard let self, self.currentSearchField?.stringValue.isEmpty ?? true else {
					return
				}
				self.setSearchFieldExpanded(false)
			}
		}
	}

	func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
		guard control === currentSearchField, commandSelector == #selector(NSResponder.cancelOperation(_:)) else {
			return false
		}
		forceSearchToEnd()
		return true
	}

	@IBAction func runSearch(_ sender: NSSearchField) {
		if sender.stringValue == "" {
			return
		}
		startSearchingIfNeeded()
		handleSearchFieldTextChange(sender)
	}

	private func handleSearchFieldTextChange(_ searchField: NSSearchField) {
		let s = searchField.stringValue
		if s == searchString {
			return
		}
		searchString = s
		updateSmartFeed()
	}

	func updateSmartFeed() {
		guard timelineSourceMode == .search, let searchString = searchString else {
			return
		}
		if searchString == lastSentSearchString {
			return
		}
		lastSentSearchString = searchString
		let smartFeed = SmartFeed(delegate: SearchFeedDelegate(searchString: searchString))
		timelineContainerViewController?.setRepresentedObjects([smartFeed], mode: .search)
		searchSmartFeed = smartFeed
		updateWindowTitle()
	}

	func forceSearchToEnd() {
		timelineSourceMode = .regular
		searchString = nil
		lastSentSearchString = nil
		if let searchField = currentSearchField {
			searchField.stringValue = ""
		}
		if isSearchFieldExpanded {
			setSearchFieldExpanded(false)
		}
		updateWindowTitle()
	}

	private func startSearchingIfNeeded() {
		timelineSourceMode = .search
		updateWindowTitle()
	}

	private func stopSearchingIfNeeded() {
		searchString = nil
		lastSentSearchString = nil
		timelineSourceMode = .regular
		timelineContainerViewController?.setRepresentedObjects(nil, mode: .search)
		updateWindowTitle()
	}
}

// MARK: - ArticleExtractorDelegate

extension MainWindowController: ArticleExtractorDelegate {

	func articleExtractionDidFail(with: Error) {
		detailViewController?.setExtracting(false)
		makeToolbarValidate()
	}

	func articleExtractionDidComplete(extractedArticle: ExtractedArticle) {
		detailViewController?.setExtracting(false)
		if let article = oneSelectedArticle, articleExtractor?.state != .cancelled {
			isShowingExtractedArticle = true
			let detailState = DetailState.extracted(article, extractedArticle, restoreArticleWindowScrollY)
			restoreArticleWindowScrollY = nil
			detailViewController?.setState(detailState, mode: timelineSourceMode)
			makeToolbarValidate()
		}
	}

}

// MARK: - Scripting Access

/*
    the ScriptingMainWindowController protocol exposes a narrow set of accessors with
    internal visibility which are very similar to some private vars.

    These would be unnecessary if the similar accessors were marked internal rather than private,
    but for now, we'll keep the stratification of visibility
*/

extension MainWindowController: ScriptingMainWindowController {
    var scriptingCurrentArticle: Article? {
        oneSelectedArticle
    }

    var scriptingSelectedArticles: [Article] {
        selectedArticles ?? []
    }

    var scriptingSelectedFeeds: [Feed] {
        selectedObjectsInSidebar()?.compactMap { $0 as? Feed } ?? []
    }
}

// MARK: - DetailViewControllerDelegate

extension MainWindowController: DetailViewControllerDelegate {

	func detailViewController(_ detailViewController: DetailViewController, mouseoverLinkDidChange link: String?) {
		mouseoverLink = link
	}

	func detailViewControllerDidRequestManagementMode(_ detailViewController: DetailViewController) {
		applyLayoutMode(.management, animated: true)
	}

	func detailViewControllerDidRequestToggleFocusMode(_ detailViewController: DetailViewController) {
		toggleFocusMode(self)
	}

	func detailViewControllerDidRequestToggleRead(_ detailViewController: DetailViewController) {
		toggleRead(self)
	}

	func detailViewControllerDidRequestToggleArchive(_ detailViewController: DetailViewController) {
		toggleStarred(self)
	}

	func detailViewControllerDidRequestOpenInBrowser(_ detailViewController: DetailViewController) {
		openArticleInBrowser(self)
	}

	func detailViewControllerDidRequestMoveToTrash(_ detailViewController: DetailViewController) {
		moveSelectedArticlesToTrash(self)
	}
}

// MARK: - MainWindowStatusBarViewDelegate

extension MainWindowController: MainWindowStatusBarViewDelegate {

	func statusBarViewGearMenu(_ statusBarView: MainWindowStatusBarView) -> NSMenu? {
		guard let menu = sidebarViewController?.statusBarMenu() else {
			return nil
		}

		var index = 0
		if AccountManager.shared.canRefresh {
			menu.insertItem(withTitle: NSLocalizedString("Refresh", comment: "Refresh"), action: #selector(AppDelegate.refreshAll(_:)), keyEquivalent: "", at: index)
			index += 1
		}

		let isSidebarHidden = sidebarSplitViewItem?.isCollapsed ?? false
		let sidebarTitle = isSidebarHidden ? NSLocalizedString("Show Sidebar", comment: "Command") : NSLocalizedString("Hide Sidebar", comment: "Command")
		menu.insertItem(withTitle: sidebarTitle, action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "", at: index)
		menu.insertItem(NSMenuItem.separator(), at: index + 1)

		return menu
	}

	func statusBarView(_ statusBarView: MainWindowStatusBarView, moveSidebarDividerTo position: CGFloat) {
		guard let splitView = splitViewController?.splitView else {
			return
		}
		let positionInWindow = statusBarView.convert(NSPoint(x: position, y: 0), to: nil)
		let positionInSplitView = splitView.convert(positionInWindow, from: nil)
		splitView.setPosition(positionInSplitView.x, ofDividerAt: 0)
	}
}

// MARK: - NSToolbarDelegate

extension NSToolbarItem.Identifier {
	static let newFeed = NSToolbarItem.Identifier("newFeed")
	static let newFolder = NSToolbarItem.Identifier("newFolder")
	static let refresh = NSToolbarItem.Identifier("refresh")
	static let newSidebarItemMenu = NSToolbarItem.Identifier("newSidebarItemMenu")
	static let timelineTrackingSeparator = NSToolbarItem.Identifier("timelineTrackingSeparator")
	static let search = NSToolbarItem.Identifier("search")
	static let markAllAsRead = NSToolbarItem.Identifier("markAllAsRead")
	static let toggleReadArticlesFilter = NSToolbarItem.Identifier("toggleReadArticlesFilter")
	static let nextUnread = NSToolbarItem.Identifier("nextUnread")
	static let markRead = NSToolbarItem.Identifier("markRead")
	static let markStar = NSToolbarItem.Identifier("markStar")
	static let readerView = NSToolbarItem.Identifier("readerView")
	static let openInBrowser = NSToolbarItem.Identifier("openInBrowser")
	static let share = NSToolbarItem.Identifier("share")
	static let articleThemeMenu = NSToolbarItem.Identifier("articleThemeMenu")
	static let cleanUp = NSToolbarItem.Identifier("cleanUp")
}

extension MainWindowController: NSToolbarDelegate {

	func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {

		switch itemIdentifier {

		case .refresh:
			let title = NSLocalizedString("Refresh", comment: "Refresh")
			return buildToolbarButton(.refresh, title, Assets.Images.refresh, "refreshAll:")

		case .newSidebarItemMenu:
			let toolbarItem = NSMenuToolbarItem(itemIdentifier: .newSidebarItemMenu)
			toolbarItem.image = Assets.Images.addNewSidebarItem
			let description = NSLocalizedString("Add Item", comment: "Add Item")
			toolbarItem.toolTip = description
			toolbarItem.label = description
			toolbarItem.showsIndicator = false
			toolbarItem.menu = buildNewSidebarItemMenu()
			return toolbarItem

		case .markAllAsRead:
			let title = NSLocalizedString("Mark All as Read", comment: "Command")
			return buildToolbarButton(.markAllAsRead, title, Assets.Images.markAllAsRead, "markAllAsRead:")

		case .toggleReadArticlesFilter:
			let title = NSLocalizedString("Read Articles Filter", comment: "Read Articles Filter")
			return buildToolbarButton(.toggleReadArticlesFilter, title, Assets.Images.filterInactive, "toggleReadArticlesFilter:")

		case .timelineTrackingSeparator:
			// Only the standard layout has a vertical divider between the timeline and the article view.
			// Column layout gets a hidden placeholder so the identifier stays in the saved configuration
			// and the separator returns when the layout does — one toolbar, one customization.
			guard timelineLayout == .standard, let splitView = splitViewController?.splitView else {
				let placeholder = NSToolbarItem(itemIdentifier: .timelineTrackingSeparator)
				placeholder.isHidden = true
				// Hidden in the toolbar, but the customization palette still lists it, so it needs a name and an image there.
				let description = NSLocalizedString("Timeline Separator", comment: "Toolbar item")
				placeholder.label = description
				placeholder.paletteLabel = description
				placeholder.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: description)
				return placeholder
			}
			return NSTrackingSeparatorToolbarItem(identifier: .timelineTrackingSeparator, splitView: splitView, dividerIndex: 1)

		case .markRead:
			let title = NSLocalizedString("Mark Read", comment: "command")
			return buildToolbarButton(.markRead, title, Assets.Images.readClosed, "toggleRead:")

		case .markStar:
			let title = NSLocalizedString("Star", comment: "Star")
			return buildToolbarButton(.markStar, title, Assets.Images.starOpen, "toggleStarred:")

		case .nextUnread:
			let title = NSLocalizedString("Next Unread", comment: "Next Unread")
			return buildToolbarButton(.nextUnread, title, Assets.Images.nextUnread, "nextUnread:")

		case .readerView:
			let toolbarItem = RSToolbarItem(itemIdentifier: .readerView)
			toolbarItem.autovalidates = true
			let description = NSLocalizedString("Reader View", comment: "Reader View")
			toolbarItem.toolTip = description
			toolbarItem.label = description
			let button = ArticleExtractorButton()
			button.action = #selector(toggleArticleExtractor(_:))
			toolbarItem.view = button
			toolbarItem.menuFormRepresentation = NSMenuItem(title: description, action: #selector(toggleArticleExtractor(_:)), keyEquivalent: "")
			return toolbarItem

		case .share:
			let title = NSLocalizedString("Share", comment: "Share button")
			return buildToolbarButton(.share, title, Assets.Images.share, "toolbarShowShareMenu:")

		case .openInBrowser:
			let title = NSLocalizedString("Open in Browser", comment: "Command")
			return buildToolbarButton(.openInBrowser, title, Assets.Images.openInBrowser, "openArticleInBrowser:")

		case .articleThemeMenu:
			// Built per toolbar: a toolbar item belongs to one toolbar, and the toolbar is rebuilt on a layout switch.
			let toolbarItem = NSMenuToolbarItem(itemIdentifier: .articleThemeMenu)
			toolbarItem.image = Assets.Images.articleTheme
			let description = NSLocalizedString("Article Theme", comment: "Article Theme")
			toolbarItem.toolTip = description
			toolbarItem.label = description
			toolbarItem.menu = ArticleThemesManager.shared.makeArticleThemeMenu()
			return toolbarItem

		case .search:
			let description = NSLocalizedString("Search", comment: "Search")
			if isSearchFieldExpanded {
				let toolbarItem = NSSearchToolbarItem(itemIdentifier: .search)
				toolbarItem.toolTip = description
				toolbarItem.label = description
				toolbarItem.preferredWidthForSearchField = 200
				toolbarItem.resignsFirstResponderWithCancel = true
				return toolbarItem
			}
			let searchImage = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: description) ?? NSImage()
			return buildToolbarButton(.search, description, searchImage, "moveFocusToSearchField:")

		case .cleanUp:
			let title = NSLocalizedString("Clean Up", comment: "Clean Up button")
			return buildToolbarButton(.cleanUp, title, Assets.Images.cleanUp, "cleanUp:")

		default:
			break
		}

		return nil
	}

	func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		[
			NSToolbarItem.Identifier.toggleSidebar,
			.refresh,
			.newSidebarItemMenu,
			.sidebarTrackingSeparator,
			.markAllAsRead,
			.toggleReadArticlesFilter,
			.timelineTrackingSeparator,
			.flexibleSpace,
			.nextUnread,
			.markRead,
			.markStar,
			.readerView,
			.openInBrowser,
			.share,
			.articleThemeMenu,
			.search,
			.cleanUp
		]
	}

	func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		[
			NSToolbarItem.Identifier.toggleSidebar,
			.sidebarTrackingSeparator,
			.flexibleSpace,
			.refresh
		]
	}

	func toolbarWillAddItem(_ notification: Notification) {
		guard let item = notification.userInfo?["item"] as? NSToolbarItem else {
			return
		}

		if item.itemIdentifier == .share, let button = item.view as? NSButton {
			// The share button should send its action on mouse down, not mouse up.
			button.sendAction(on: .leftMouseDown)
		}

		if item.itemIdentifier == .search, let searchItem = item as? NSSearchToolbarItem {
			searchItem.searchField.delegate = self
			searchItem.searchField.target = self
			searchItem.searchField.action = #selector(runSearch(_:))
			currentSearchField = searchItem.searchField
		}

		if !isRelocatingSidebarToolbarItems {
			DispatchQueue.main.async { [weak self] in
				self?.updateTimelineMinimumThicknessForToolbar()
			}
		}
	}

	func toolbarDidRemoveItem(_ notification: Notification) {
		guard let item = notification.userInfo?["item"] as? NSToolbarItem else {
			return
		}

		if item.itemIdentifier == .search, let searchItem = item as? NSSearchToolbarItem {
			searchItem.searchField.delegate = nil
			searchItem.searchField.target = nil
			searchItem.searchField.action = nil
			currentSearchField = nil
		}

		if !isRelocatingSidebarToolbarItems {
			DispatchQueue.main.async { [weak self] in
				self?.updateTimelineMinimumThicknessForToolbar()
			}
		}
	}
}

// MARK: - Private

private extension MainWindowController {

	// MARK: - Layout

	/// Builds the split views for `layout` around the existing panes, replacing any current ones.
	/// Selection, loaded articles, and the article view’s web view all survive, since the panes are reparented, not recreated.
	func installSplitViewController(for layout: TimelineLayout) {
		guard let window, let sidebarViewController, let timelineContainerViewController, let detailViewController else {
			return
		}

		rememberCurrentLayoutGeometry()
		let savedFrame = window.frame
		let isSidebarHidden = sidebarSplitViewItem?.isCollapsed ?? false
		let firstResponderView = window.firstResponder as? NSView

		window.toolbar = nil

		magicPlusOverlayView.removeFromSuperview()
		readingGeometryBeforeFocus = nil
		layoutTransitionID = nil
		detachSplitViewControllers()

		let newSplitViewController: NSSplitViewController
		switch layout {
		case .standard:
			newSplitViewController = makeStandardSplitViewController(sidebar: sidebarViewController, timeline: timelineContainerViewController, detail: detailViewController)
		case .column:
			let columnLayoutSplitViewControllers = makeColumnLayoutSplitViewControllers(sidebar: sidebarViewController, timeline: timelineContainerViewController, detail: detailViewController)
			newSplitViewController = columnLayoutSplitViewControllers.split
			contentSplitViewController = columnLayoutSplitViewControllers.content
		}
		splitViewController = newSplitViewController
		timelineLayout = layout
		detailViewController.setIgnoresHorizontalSafeArea(layout == .standard)
		if window.contentViewController !== mainWindowContentViewController {
			window.contentViewController = mainWindowContentViewController
		}
		mainWindowContentViewController.splitViewController = newSplitViewController
		installMagicPlusOverlay()
		if window.frame != savedFrame && !window.styleMask.contains(.fullScreen) {
			window.setFrame(savedFrame, display: false)
		}

		// Rillink V1.0 uses quiet inline 44pt pane top bars integrated directly into the transparent titlebar
		// instead of a native NSToolbar (eliminating floating toolbar pills and extra vertical chrome).
		window.toolbar = nil

		window.contentView?.layoutSubtreeIfNeeded()
		applyRememberedGeometry()
		sidebarSplitViewItem?.isCollapsed = isSidebarHidden
		timelineContainerViewController.setSidebarCollapsed(isSidebarHidden)

		if let firstResponderView, firstResponderView.window === window {
			window.makeFirstResponder(firstResponderView)
		} else {
			currentTimelineViewController?.focus()
		}
		window.recalculateKeyViewLoop()
		observeSplitViewForStatusBar()
		invalidateRestorableState()
	}

	/// Removes the sidebar and timeline tracking separators, returning their identifiers and positions in ascending order.
	func removeTrackingSeparatorsFromToolbar() -> [(NSToolbarItem.Identifier, Int)] {
		guard let toolbar = window?.toolbar else {
			return []
		}
		let separatorIdentifiers: Set<NSToolbarItem.Identifier> = [.sidebarTrackingSeparator, .timelineTrackingSeparator]
		let separators = toolbar.items.enumerated().filter { separatorIdentifiers.contains($0.element.itemIdentifier) }.map { ($0.element.itemIdentifier, $0.offset) }
		for (_, index) in separators.reversed() {
			toolbar.removeItem(at: index)
		}
		return separators
	}

	func detachSplitViewControllers() {
		sidebarCollapseObservation?.invalidate()
		sidebarCollapseObservation = nil
		// NSSplitViewItem requires a parentless view controller, so remove the panes from the old split views first.
		if let contentSplitViewController {
			for item in contentSplitViewController.splitViewItems.reversed() {
				contentSplitViewController.removeSplitViewItem(item)
			}
		}
		if let splitViewController {
			for item in splitViewController.splitViewItems.reversed() {
				splitViewController.removeSplitViewItem(item)
			}
		}
		contentSplitViewController = nil
		splitViewController = nil
	}

	func makeStandardSplitViewController(sidebar: SidebarViewController, timeline: TimelineContainerViewController, detail: DetailViewController) -> NSSplitViewController {
		let splitViewController = makeEmptySplitViewController(isVertical: true)

		let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
		sidebarItem.holdingPriority = NSLayoutConstraint.Priority(Self.sidebarHoldingPriority)
		sidebarItem.minimumThickness = DesignTokens.Layout.sidebarMinWidth
		sidebarItem.maximumThickness = DesignTokens.Layout.sidebarMaxWidth
		sidebarItem.canCollapse = true
		sidebarItem.titlebarSeparatorStyle = .none

		let timelineItem = NSSplitViewItem(contentListWithViewController: timeline)
		timelineItem.holdingPriority = NSLayoutConstraint.Priority(Self.timelineHoldingPriority)
		timelineItem.minimumThickness = Self.timelineMinimumWidth
		timelineItem.canCollapse = true
		timelineItem.titlebarSeparatorStyle = .none
		if #available(macOS 26.0, *) {
			// Keep the timeline adjacent to the opaque sidebar rather than extending underneath it.
			// Allowing underlap causes simultaneous sidebar + timeline collapse/expand (Focus mode)
			// to animate out of sync, continuously reflow the timeline table, and jump on completion.
			timelineItem.automaticallyAdjustsSafeAreaInsets = false
		}

		let detailItem = NSSplitViewItem(viewController: detail)
		detailItem.minimumThickness = CGFloat(Self.detailViewMinimumWidth)
		detailItem.canCollapse = true
		detailItem.titlebarSeparatorStyle = .none

		splitViewController.splitViewItems = [sidebarItem, timelineItem, detailItem]
		sidebar.splitViewItem = sidebarItem
		return splitViewController
	}

	/// Returns the outer split (sidebar and content) and the content split (timeline above detail) it contains.
	func makeColumnLayoutSplitViewControllers(sidebar: SidebarViewController, timeline: TimelineContainerViewController, detail: DetailViewController) -> (split: NSSplitViewController, content: NSSplitViewController) {
		let contentSplitViewController = makeEmptySplitViewController(isVertical: false, splitView: ColumnLayoutSplitView())
		contentSplitViewController.splitView.dividerStyle = .paneSplitter

		let timelineItem = NSSplitViewItem(viewController: timeline)
		timelineItem.holdingPriority = NSLayoutConstraint.Priority(Self.timelineHoldingPriority)
		timelineItem.minimumThickness = Self.timelineMinimumHeight
		timelineItem.canCollapse = false

		let detailItem = NSSplitViewItem(viewController: detail)
		detailItem.minimumThickness = Self.detailViewMinimumHeight
		detailItem.canCollapse = false

		contentSplitViewController.splitViewItems = [timelineItem, detailItem]

		let splitViewController = makeEmptySplitViewController(isVertical: true)

		let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
		sidebarItem.holdingPriority = NSLayoutConstraint.Priority(Self.sidebarHoldingPriority)
		sidebarItem.minimumThickness = DesignTokens.Layout.sidebarMinWidth

		let contentItem = NSSplitViewItem(viewController: contentSplitViewController)
		if #available(macOS 26.0, *) {
			contentItem.automaticallyAdjustsSafeAreaInsets = true
		} else {
			contentItem.titlebarSeparatorStyle = .line
		}

		splitViewController.splitViewItems = [sidebarItem, contentItem]
		sidebar.splitViewItem = sidebarItem
		return (splitViewController, contentSplitViewController)
	}

	func makeEmptySplitViewController(isVertical: Bool, splitView: NSSplitView = MainWindowSplitView()) -> NSSplitViewController {
		let splitViewController = NSSplitViewController()
		splitViewController.splitView = splitView
		splitViewController.splitView.isVertical = isVertical
		splitViewController.splitView.dividerStyle = .thin
		splitViewController.splitView.wantsLayer = true
		return splitViewController
	}

	func makeToolbar() -> NSToolbar {
		let toolbar = NSToolbar(identifier: Self.toolbarIdentifier)
		toolbar.allowsUserCustomization = true
		toolbar.autosavesConfiguration = true
		toolbar.displayMode = .iconOnly
		toolbar.delegate = self
		return toolbar
	}

	var currentTimelineViewController: TimelineViewController? {
		return timelineContainerViewController?.currentTimelineViewController
	}

	var regularTimelineViewController: TimelineViewController? {
		return timelineContainerViewController?.regularTimelineViewController
	}

	var sidebarSplitViewItem: NSSplitViewItem? {
		splitViewController?.splitViewItems.first
	}

	var timelineSplitViewItem: NSSplitViewItem? {
		guard timelineLayout == .standard, let items = splitViewController?.splitViewItems, items.count >= 3 else {
			return nil
		}
		return items[1]
	}

	var detailSplitViewItem: NSSplitViewItem? {
		guard timelineLayout == .standard, let items = splitViewController?.splitViewItems, items.count >= 3 else {
			return nil
		}
		return items[2]
	}

	// MARK: - Rillink Three-Mode Layout Engine

	func applyLayoutMode(_ mode: MainWindowLayoutMode, animated: Bool, completion: (() -> Void)? = nil) {
		let previousMode = layoutMode
		layoutMode = mode

		guard timelineLayout == .standard,
			  let splitView = splitViewController?.splitView,
			  let sidebarItem = sidebarSplitViewItem,
			  let timelineItem = timelineSplitViewItem,
			  let detailItem = detailSplitViewItem else {
			completion?()
			return
		}

		let duration = (mode == .focus || previousMode == .focus) ? Motion.spatial : Motion.layoutTransition
		let shouldAnimate = animated && !Motion.reduceMotion
		let isManagement = (mode == .management)
		let isFocus = (mode == .focus)
		if isFocus, previousMode == .reading, readingGeometryBeforeFocus == nil {
			let sidebarWidth = sidebarItem.isCollapsed ? nil : splitView.arrangedSubviews[0].frame.width
			let readerDividerPosition = splitView.arrangedSubviews[2].frame.minX - splitView.dividerThickness
			readingGeometryBeforeFocus = (sidebarWidth, readerDividerPosition)
		}
		let readingGeometry = mode == .reading ? readingGeometryBeforeFocus : nil
		let deferDividerPositions = previousMode == .focus || readingGeometry != nil
		let collapseSidebar = isFocus || (readingGeometry != nil && readingGeometry?.sidebarWidth == nil)
		let transitionID = UUID()
		layoutTransitionID = transitionID

		detailViewController?.setFocusMode(isFocus)
		if isFocus {
			magicPlusOverlayView.setOverlayVisible(false, animated: shouldAnimate)
		} else if previousMode == .focus {
			// Keep the floating add button hidden while the sidebar & timeline panes glide back in,
			// then reveal it smoothly once the timeline settles at its final width.
			magicPlusOverlayView.setOverlayVisible(false, animated: false)
		} else if magicPlusOverlayView.isHidden || magicPlusOverlayView.alphaValue < 0.99 {
			magicPlusOverlayView.setOverlayVisible(true, animated: false)
		}

		// When expanding out of Management mode, unhide detail view before animating so it glides in smoothly.
		if !isManagement, let detailView = detailViewController?.view, detailView.isHidden {
			detailView.alphaValue = shouldAnimate ? 0.0 : 1.0
			detailView.isHidden = false
		}

		let finish: @Sendable @MainActor () -> Void = { [weak self] in
			guard let self, self.layoutTransitionID == transitionID else {
				return
			}
			if deferDividerPositions {
				// AppKit restores collapsed panes' geometry during the animation. Only adjust dividers
				// if the settled frame differs (e.g. after a window resize while in Focus mode).
				self.window?.contentView?.layoutSubtreeIfNeeded()
				if let readingGeometry {
					if let sidebarWidth = readingGeometry.sidebarWidth {
						let currentSidebarWidth = splitView.arrangedSubviews[0].frame.width
						if abs(currentSidebarWidth - sidebarWidth) > 0.5 {
							splitView.setPosition(sidebarWidth, ofDividerAt: 0)
						}
					}
					let minimum = splitView.minPossiblePositionOfDivider(at: 1)
					let maximum = splitView.maxPossiblePositionOfDivider(at: 1)
					let dividerPosition = min(max(readingGeometry.readerDividerPosition, minimum), maximum)
					let currentDividerPosition = splitView.arrangedSubviews[2].frame.minX - splitView.dividerThickness
					if abs(currentDividerPosition - dividerPosition) > 0.5 {
						splitView.setPosition(dividerPosition, ofDividerAt: 1)
					}
				} else {
					self.applyPreferredDividerWidths(for: mode, in: splitView)
				}
			}
			if isManagement {
				self.detailViewController?.view.isHidden = true
				self.detailViewController?.view.alphaValue = 1.0
			}
			if !isFocus {
				self.readingGeometryBeforeFocus = nil
			}
			self.layoutTransitionID = nil
			self.updateTimelineMinimumThicknessForToolbar()
			self.timelineContainerViewController?.fitTimelineToVisibleWidth(forceRowRelayout: isManagement || previousMode == .management)
			if !isFocus && (previousMode == .focus || self.magicPlusOverlayView.isHidden || self.magicPlusOverlayView.alphaValue < 0.99) {
				self.window?.contentView?.layoutSubtreeIfNeeded()
				self.magicPlusOverlayView.setOverlayVisible(true, animated: shouldAnimate)
			}
			completion?()
		}

		timelineContainerViewController?.setManagementMode(isManagement, animated: shouldAnimate)
		if shouldAnimate {
			Motion.animate(duration: duration, timingFunction: Motion.easeLayout, allowsImplicitAnimation: true, animations: {
				sidebarItem.animator().isCollapsed = collapseSidebar
				timelineItem.animator().isCollapsed = isFocus
				detailItem.animator().isCollapsed = isManagement
				self.detailViewController?.view.animator().alphaValue = isManagement ? 0.0 : 1.0
				if !deferDividerPositions {
					self.applyPreferredDividerWidths(for: mode, in: splitView.animator())
				}
			}, completion: finish)
		} else {
			sidebarItem.isCollapsed = collapseSidebar
			timelineItem.isCollapsed = isFocus
			detailItem.isCollapsed = isManagement
			detailViewController?.view.alphaValue = 1.0
			if !deferDividerPositions {
				applyPreferredDividerWidths(for: mode, in: splitView)
			}
			finish()
		}
	}

	func applyPreferredDividerWidths(for mode: MainWindowLayoutMode, in splitView: NSSplitView) {
		let totalWidth = splitView.bounds.width
		guard totalWidth > 400 else {
			return
		}
		switch mode {
		case .management:
			splitView.setPosition(DesignTokens.Layout.sidebarManagementWidth, ofDividerAt: 0)
		case .reading:
			let sidebarW = DesignTokens.Layout.sidebarReadingWidth
			let listW = DesignTokens.Layout.listReadingWidth
			splitView.setPosition(sidebarW, ofDividerAt: 0)
			if totalWidth - sidebarW - listW >= CGFloat(Self.detailViewMinimumWidth) {
				splitView.setPosition(sidebarW + splitView.dividerThickness + listW, ofDividerAt: 1)
			}
		case .focus:
			break
		}
	}

	@objc func toggleSidebarPane(_ sender: Any?) {
		guard let sidebarItem = sidebarSplitViewItem else {
			return
		}
		if layoutMode == .focus {
			applyLayoutMode(.reading, animated: true)
			return
		}
		let shouldCollapse = !sidebarItem.isCollapsed
		if !Motion.reduceMotion {
			Motion.animate(duration: Motion.layoutTransition, timingFunction: Motion.easeLayout, allowsImplicitAnimation: true) {
				sidebarItem.animator().isCollapsed = shouldCollapse
			}
		} else {
			sidebarItem.isCollapsed = shouldCollapse
		}
		timelineContainerViewController?.setSidebarCollapsed(shouldCollapse)
	}

	func installMagicPlusOverlay() {
		guard let hostView = timelineContainerViewController?.view else {
			return
		}
		magicPlusOverlayView.contextProvider = { [weak self] in
			guard let obj = self?.currentFeedOrFolder else {
				return .general
			}
			if obj === SmartFeedsController.shared.inboxFeed {
				return .inbox
			}
			if obj is Feed || obj is Folder {
				return .subscriptions
			}
			return .general
		}
		magicPlusOverlayView.onAddSubscription = { [weak self] in
			guard self != nil else {
				return
			}
			appDelegate.showAddFeedWindow(preservingSelection: true)
		}
		magicPlusOverlayView.onNewFolder = { [weak self] in
			NSApp.sendAction(#selector(AppDelegate.showAddFolderWindow(_:)), to: nil, from: self)
		}
		magicPlusOverlayView.onOpenNewsletterSetup = { [weak self] in
			appDelegate.showPreferencesWindow(selectingTab: "Newsletters")
			_ = self
		}
		// Do not switch sidebar selection after saving a link so the currently open article keeps focus.
		magicPlusOverlayView.onDidSaveLink = nil
		magicPlusOverlayView.onCardVisibilityChanged = { [weak self] in
			self?.currentTimelineViewController?.tableView?.refreshArticleHover()
		}

		magicPlusOverlayView.install(in: mainWindowContentViewController.view, anchoredTo: hostView)
	}

	func configureQuickFind() {
		quickFindWindowController.onSelectResult = { [weak self] result in
			guard let self else {
				return
			}
			switch result {
			case .smartFeed(let item):
				self.sidebarViewController?.selectFeed(item)
			case .feed(let feed):
				self.sidebarViewController?.selectFeed(feed)
			case .folder(let folder):
				self.sidebarViewController?.selectFeed(folder)
			case .article(let article):
				if let feed = article.feed {
					self.sidebarViewController?.selectFeed(feed)
				}
				self.currentTimelineViewController?.goToDeepLink(for: article.pathUserInfo)
				self.applyLayoutMode(.reading, animated: true)
				self.makeTimelineViewFirstResponder()
			}
		}
	}

	func installKeyboardMonitor() {
		guard keyEventMonitor == nil else {
			return
		}
		keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard let self, let window = self.window, window.attachedSheet == nil else {
				return event
			}
			if self.handleRillinkKeyEvent(event, in: window) {
				return nil
			}
			return event
		}
	}

	func handleEscape(isRepeat: Bool) -> Bool {
		if let window, RillinkDropdownPresenter.shared.dismiss(ifPresentedIn: window) {
			return true
		}
		if detailViewController?.closeTypographyPopover() == true {
			return true
		}
		if detailViewController?.isFindBarVisible == true {
			detailViewController?.hideFindBar()
			return true
		}
		if magicPlusOverlayView.isExpanded {
			magicPlusOverlayView.closeAll(animated: true)
			return true
		}
		guard !isRepeat, let detailSplitViewItem else {
			return false
		}
		if layoutMode == .focus {
			applyLayoutMode(.reading, animated: true)
			return true
		}
		// A rebuilt split view or a moved divider can expose the reader outside a mode transition.
		let readerIsVisible = layoutTransitionID == nil && !detailSplitViewItem.isCollapsed && !detailSplitViewItem.viewController.view.isHidden
		if layoutMode == .reading || readerIsVisible {
			applyLayoutMode(.management, animated: true)
			makeTimelineViewFirstResponder()
			return true
		}
		return false
	}

	func handleRillinkKeyEvent(_ event: NSEvent, in window: NSWindow) -> Bool {
		let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
		let eventWindow = event.window ?? NSApp.keyWindow
		let isEscape = flags.isEmpty && event.keyCode == 53
		let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
		let isQuickFindShortcut = flags == [.command] && chars == "k"

		if eventWindow === quickFindWindowController.window {
			if isEscape || isQuickFindShortcut {
				quickFindWindowController.dismiss()
				return true
			}
			return false
		}

		guard eventWindow === window else {
			if isEscape, let eventWindow {
				return detailViewController?.closeTypographyPopover(in: eventWindow) == true
			}
			return false
		}
		if isEscape {
			return handleEscape(isRepeat: event.isARepeat)
		}
		if isQuickFindShortcut {
			if !event.isARepeat {
				showQuickFind(self)
			}
			return true
		}

		// Allow normal typing when focused in a text field / editor.
		if window.firstResponder is NSTextView {
			return false
		}

		// Command shortcuts (Section 5.5)
		if flags == [.command] {
			switch chars {
			case "1": gotoInbox(self); return true
			case "2": gotoNewsletter(self); return true
			case "3": gotoAllUnread(self); return true
			case "4": gotoAllArticles(self); return true
			case "5": gotoStarred(self); return true
			case "6": gotoTrash(self); return true
			case "n": toggleMagicPlus(self); return true
			case "f": showInReaderFind(self); return true
			case "\\": toggleSidebarPane(self); return true
			default: break
			}
		}

		if flags == [.command, .shift] && chars == "f" {
			toggleFocusMode(self)
			return true
		}

		// Single-key shortcuts (no modifiers)
		if flags.isEmpty {
			switch event.keyCode {
			case 36: // Return
				if layoutMode == .management && oneSelectedArticle != nil {
					enterReadingMode(self)
					return true
				}
			case 124: // Right arrow: enter Reading mode from timeline in Management mode (Section 5.5)
				if layoutMode == .management,
				   oneSelectedArticle != nil,
				   let responder = window.firstResponder as? NSView,
				   let timelineView = currentTimelineViewController?.view,
				   responder.isDescendant(of: timelineView) {
					enterReadingMode(self)
					return true
				}
			case 123: // Left arrow: return to Management from Reader focus (Section 5.5)
				if let responder = window.firstResponder as? NSView,
				   let detailView = detailViewController?.view,
				   responder.isDescendant(of: detailView) {
					if layoutMode == .focus {
						applyLayoutMode(.reading, animated: true)
						return true
					}
					if layoutMode == .reading {
						applyLayoutMode(.management, animated: true)
						currentTimelineViewController?.focus()
						return true
					}
				}
			case 51: // Backspace / Delete
				if let selected = selectedArticles, !selected.isEmpty {
					if selected.allSatisfy(\.isTrashedArticle) {
						Task { @MainActor in
							try? await TrashRetentionManager.shared.deletePermanently(selected)
						}
						return true
					} else if selected.contains(where: \.canMoveToTrash) {
						moveSelectedArticlesToTrash(self)
						return true
					}
				}
			default:
				break
			}

			switch chars {
			case "j":
				currentTimelineViewController?.selectNextDown(self)
				return true
			case "k":
				currentTimelineViewController?.selectNextUp(self)
				return true
			case "m":
				toggleRead(self)
				return true
			case "e":
				toggleStarred(self)
				return true
			case "u":
				toggleReadArticlesFilter(self)
				return true
			case "/":
				showQuickFind(self)
				return true
			default:
				break
			}
		}

		return false
	}

	var selectedArticles: [Article]? {
		return currentTimelineViewController?.selectedArticles
	}

	var oneSelectedArticle: Article? {
		if let articles = selectedArticles {
			return articles.count == 1 ? articles[0] : nil
		}
		return nil
	}

	var currentLink: String? {
		return oneSelectedArticle?.preferredLink
	}

	// MARK: - State Restoration

	func savableState() -> MainWindowState {
		let isFullScreen = window?.styleMask.contains(.fullScreen) ?? false
		let isSidebarHidden = sidebarSplitViewItem?.isCollapsed ?? false

		rememberCurrentLayoutGeometry()

		return MainWindowState(isFullScreen: isFullScreen,
							   splitViewWidths: rememberedStandardLayoutWidths,
							   columnLayoutTimelineHeight: rememberedColumnLayoutTimelineHeight,
							   isSidebarHidden: isSidebarHidden,
							   sidebarWindowState: sidebarViewController?.windowState,
							   timelineWindowState: timelineContainerViewController?.windowState,
							   detailWindowState: detailViewController?.windowState)
	}

	/// Reads the live split view positions into the remembered geometry for the current layout.
	/// The sidebar is shared by both layouts, so its width is always refreshed.
	func rememberCurrentLayoutGeometry() {
		guard let splitView = splitViewController?.splitView, let window, let sidebarView = splitView.arrangedSubviews.first else {
			return
		}
		let dividerThickness = splitView.dividerThickness
		let isSidebarHidden = sidebarSplitViewItem?.isCollapsed ?? false
		let visibleSidebarWidth = isSidebarHidden ? 0.0 : sidebarView.frame.width
		// While collapsed, keep the last visible width so a rebuilt split view can reopen the sidebar at that width.
		let previousSidebarWidth = rememberedStandardLayoutWidths.count == 3 ? rememberedStandardLayoutWidths[0] : 0
		let sidebarWidth = isSidebarHidden ? previousSidebarWidth : Int(floor(visibleSidebarWidth))

		switch timelineLayout {
		case .standard:
			guard splitView.arrangedSubviews.count == 3 else {
				return
			}
			let detailWidth = splitView.arrangedSubviews[2].frame.width
			// Starting with macOS 26, timelineWidth has to be calculated —
			// because its width is greater than its apparent width,
			// so that things can slide under the sidebar.
			let dividerCount: CGFloat = isSidebarHidden ? 1.0 : 2.0
			let timelineWidth = window.frame.width - (visibleSidebarWidth + detailWidth + (dividerThickness * dividerCount))
			rememberedStandardLayoutWidths = [sidebarWidth, Int(floor(timelineWidth)), Int(floor(detailWidth))]

		case .column:
			if rememberedStandardLayoutWidths.count == 3 {
				rememberedStandardLayoutWidths[0] = sidebarWidth
			} else {
				rememberedStandardLayoutWidths = [sidebarWidth, 0, 0]
			}
			if let timelineView = contentSplitViewController?.splitView.arrangedSubviews.first {
				rememberedColumnLayoutTimelineHeight = Int(floor(timelineView.frame.height))
			}
		}
	}

	func applyRememberedGeometry() {
		guard let splitView = splitViewController?.splitView else {
			return
		}
		let widths = rememberedStandardLayoutWidths

		switch timelineLayout {
		case .standard:
			guard widths.count == 3 else {
				return
			}
			let timelineWidth = CGFloat(widths[1])
			// The sidebar is positioned expanded here and collapsed by the caller afterward. A zero sidebar width
			// comes from state saved before the collapsed width was kept (7.1.x) — keep the default width.
			if widths[0] > 0 {
				let sidebarWidth = min(max(CGFloat(widths[0]), DesignTokens.Layout.sidebarMinWidth), DesignTokens.Layout.sidebarMaxWidth)
				splitView.setPosition(sidebarWidth, ofDividerAt: 0)
			}
			// Only position the second divider when the reader pane is active (3-pane Reading mode).
			// In 2-pane Management mode, moving divider 1 would uncollapse the detail pane out of sync with `layoutMode`.
			if timelineWidth > 0 && layoutMode == .reading {
				let sidebarWidth = splitView.arrangedSubviews[0].frame.width
				let secondDividerPosition = sidebarWidth + splitView.dividerThickness + timelineWidth
				splitView.setPosition(secondDividerPosition, ofDividerAt: 1)
			}

		case .column:
			let sidebarWidth = widths.count == 3 && widths[0] > 0 ? CGFloat(widths[0]) : DesignTokens.Layout.sidebarReadingWidth
			splitView.setPosition(max(sidebarWidth, DesignTokens.Layout.sidebarMinWidth), ofDividerAt: 0)
			guard let contentSplitView = contentSplitViewController?.splitView else {
				return
			}
			let timelineHeight: CGFloat
			if rememberedColumnLayoutTimelineHeight > 0 {
				timelineHeight = CGFloat(rememberedColumnLayoutTimelineHeight)
			} else {
				timelineHeight = floor(contentSplitView.bounds.height * Self.defaultColumnLayoutTimelineHeightFraction)
			}
			contentSplitView.setPosition(timelineHeight, ofDividerAt: 0)
		}
	}

	func restoreState(from state: MainWindowState) {
		if state.isFullScreen {
			// Defer the toggle — during launch the window isn't on screen yet,
			// and AppKit ignores toggleFullScreen for windows not yet on screen.
			Task { @MainActor in
				guard let window = self.window, !window.styleMask.contains(.fullScreen) else {
					return
				}
				window.toggleFullScreen(nil)
			}
		}
		restoreSplitViewState(from: state)

		sidebarViewController?.restoreState(from: state.sidebarWindowState)

		timelineContainerViewController?.restoreState(from: state.timelineWindowState)
		restoreArticleWindowScrollY = state.detailWindowState?.windowScrollY

		let isShowingExtractedArticle = state.detailWindowState?.isShowingExtractedArticle ?? false
		if isShowingExtractedArticle {
			startArticleExtractorForCurrentLink()
		}
	}

	/// Restore state using pre-secure-state-restoration data.
	///
	/// It’s up to the caller to call this only when:
	/// 1. Legacy state exists, and
	/// 2. Secure state data does not exist.
	///
	/// TODO: delete this for NetNewsWire 7.
	func restoreLegacyState(from state: [AnyHashable: Any]) {
		if let fullScreen = state[UserInfoKey.windowFullScreenState] as? Bool, fullScreen {
			window?.toggleFullScreen(self)
		}
		restoreLegacySplitViewState(from: state)

		sidebarViewController?.restoreLegacyState(from: state)

		let articleWindowScrollY = state[UserInfoKey.articleWindowScrollY] as? CGFloat
		restoreArticleWindowScrollY = articleWindowScrollY
		timelineContainerViewController?.restoreLegacyState(from: state)

		let isShowingExtractedArticle = state[UserInfoKey.isShowingExtractedArticle] as? Bool ?? false
		if isShowingExtractedArticle {
			restoreArticleWindowScrollY = articleWindowScrollY
			startArticleExtractorForCurrentLink()
		}
	}

	// MARK: - Command Validation

	func canCopyArticleURL() -> Bool {
		guard let selectedArticles else {
			return false
		}

		for article in selectedArticles {
			if article.preferredLink != nil {
				return true
			}
		}
		return false
	}

	func canCopyExternalURL() -> Bool {
		guard let selectedArticles else {
			return false
		}

		for article in selectedArticles {
			if article.externalLink != nil {
				return true
			}
		}
		return false
	}

	func canGoToNextUnread(wrappingToTop wrapping: Bool = false) -> Bool {

		guard let timelineViewController = currentTimelineViewController, let sidebarViewController = sidebarViewController else {
			return false
		}

		// When the only unread article in the account is the one already selected, Next Unread has nowhere to go.
		// This state persists on Mac when the selected article is marked read on selection and then manually marked unread again.
		// <https://github.com/Ranchero-Software/NetNewsWire/issues/5008>
		if AccountManager.shared.unreadCount == 1, timelineViewController.selectedArticles.count == 1, let article = timelineViewController.selectedArticles.first, !article.status.read {
			return false
		}

		// TODO: handle search mode
		return timelineViewController.canGoToNextUnread(wrappingToTop: wrapping) || sidebarViewController.canGoToNextUnread(wrappingToTop: wrapping)
	}

	func canMarkAllAsRead() -> Bool {

		return currentTimelineViewController?.canMarkAllAsRead() ?? false
	}

	func validateToggleRead(_ item: NSValidatedUserInterfaceItem) -> Bool {

		let validationStatus = currentTimelineViewController?.markReadCommandStatus() ?? .canDoNothing
		let markingRead: Bool
		let result: Bool

		switch validationStatus {
		case .canMark:
			markingRead = true
			result = true
		case .canUnmark:
			markingRead = false
			result = true
		case .canDoNothing:
			markingRead = true
			result = false
		}

		let commandName = markingRead ? NSLocalizedString("Mark as Read", comment: "Command") : NSLocalizedString("Mark as Unread", comment: "Command")

		if let toolbarItem = item as? NSToolbarItem {
			toolbarItem.toolTip = commandName
			// Text Only toolbar mode shows the label and menu form representation, so they need to track state too.
			let shortName = markingRead ? NSLocalizedString("Mark Read", comment: "command") : NSLocalizedString("Mark Unread", comment: "command")
			toolbarItem.label = shortName
			toolbarItem.menuFormRepresentation?.title = shortName
		}

		if let menuItem = item as? NSMenuItem {
			menuItem.title = commandName
		}

		if let toolbarItem = item as? NSToolbarItem, let button = toolbarItem.view as? NSButton {
			button.image = markingRead ? Assets.Images.readClosed : Assets.Images.readOpen
		}

		return result
	}

	func validateToggleArticleExtractor(_ item: NSValidatedUserInterfaceItem) -> Bool {
		guard !AppDefaults.isDeveloperBuild else {
			return false
		}

		guard let toolbarItem = item as? NSToolbarItem, let toolbarButton = toolbarItem.view as? ArticleExtractorButton else {
			if let menuItem = item as? NSMenuItem {
				menuItem.state = isShowingExtractedArticle ? .on : .off
			}
			return currentLink != nil
		}

		if currentTimelineViewController?.selectedArticles.first?.feed != nil {
			toolbarButton.isEnabled = true
		}

		guard let state = articleExtractor?.state else {
			toolbarButton.buttonState = .off
			return currentLink != nil
		}

		switch state {
		case .processing:
			toolbarButton.buttonState = .animated
		case .failedToParse:
			toolbarButton.buttonState = .error
		case .ready, .cancelled, .complete:
			toolbarButton.buttonState = isShowingExtractedArticle ? .on : .off
		}

		return state != .processing
	}

	func canMarkAboveArticlesAsRead() -> Bool {
		return currentTimelineViewController?.canMarkAboveArticlesAsRead() ?? false
	}

	func canMarkBelowArticlesAsRead() -> Bool {
		return currentTimelineViewController?.canMarkBelowArticlesAsRead() ?? false
	}

	func canShowShareMenu() -> Bool {

		guard let selectedArticles = selectedArticles else {
			return false
		}
		return !selectedArticles.isEmpty
	}

	func validateToggleStarred(_ item: NSValidatedUserInterfaceItem) -> Bool {

		let validationStatus = currentTimelineViewController?.markStarredCommandStatus() ?? .canDoNothing
		let starring: Bool
		let result: Bool

		switch validationStatus {
		case .canMark:
			starring = true
			result = true
		case .canUnmark:
			starring = false
			result = true
		case .canDoNothing:
			starring = true
			result = false
		}

		let commandName = starring ? NSLocalizedString("Mark as Starred", comment: "Command") : NSLocalizedString("Mark as Unstarred", comment: "Command")

		if let toolbarItem = item as? NSToolbarItem {
			toolbarItem.toolTip = commandName
			// Text Only toolbar mode shows the label and menu form representation, so they need to track state too.
			let shortName = starring ? NSLocalizedString("Star", comment: "Star") : NSLocalizedString("Unstar", comment: "Unstar")
			toolbarItem.label = shortName
			toolbarItem.menuFormRepresentation?.title = shortName
		}

		if let menuItem = item as? NSMenuItem {
			menuItem.title = commandName
		}

		if let toolbarItem = item as? NSToolbarItem, let button = toolbarItem.view as? NSButton {
			button.image = starring ? Assets.Images.starOpen : Assets.Images.starClosed
		}

		return result
	}

	func validateCleanUp(_ item: NSValidatedUserInterfaceItem) -> Bool {
		return timelineContainerViewController?.isCleanUpAvailable ?? false
	}

	func validateToggleReadFeeds(_ item: NSValidatedUserInterfaceItem) -> Bool {
		guard let menuItem = item as? NSMenuItem else { return false }

		let showCommand = NSLocalizedString("Show Read Feeds", comment: "Command")
		let hideCommand = NSLocalizedString("Hide Read Feeds", comment: "Command")
		menuItem.title = sidebarViewController?.isReadFiltered ?? false ? showCommand : hideCommand
		return true
	}

	func validateSortArticlesByField(_ item: NSValidatedUserInterfaceItem) -> Bool {
		guard let sortParameters = timelineContainerViewController?.sortParameters, let menuItem = item as? NSMenuItem, let identifier = menuItem.identifier, let key = ArticleSortKey(rawValue: identifier.rawValue) else {
			return false
		}
		menuItem.state = sortParameters.key == key ? .on : .off
		return true
	}

	/// The direction items are worded for the current field: Oldest/Newest for date, A to Z for text, Ascending/Descending for flags.
	func validateSortDirection(_ item: NSValidatedUserInterfaceItem, direction: ComparisonResult) -> Bool {
		guard let sortParameters = timelineContainerViewController?.sortParameters, let menuItem = item as? NSMenuItem else {
			return false
		}
		menuItem.title = sortParameters.key.localizedDirectionTitle(ascending: direction == .orderedAscending)
		menuItem.state = sortParameters.direction == direction ? .on : .off
		return true
	}

	func validateToggleReadArticles(_ item: NSValidatedUserInterfaceItem) -> Bool {
		let showCommand = NSLocalizedString("Show Read Articles", comment: "Command")
		let hideCommand = NSLocalizedString("Hide Read Articles", comment: "Command")

		guard let isReadFiltered = timelineContainerViewController?.isReadFiltered else {
			(item as? NSMenuItem)?.title = hideCommand
			if let toolbarItem = item as? NSToolbarItem, let button = toolbarItem.view as? NSButton {
				toolbarItem.toolTip = hideCommand
				button.image = Assets.Images.filterInactive
			}
			return false
		}

		if isReadFiltered {
			(item as? NSMenuItem)?.title = showCommand
			if let toolbarItem = item as? NSToolbarItem, let button = toolbarItem.view as? NSButton {
				toolbarItem.toolTip = showCommand
				button.image = Assets.Images.filterActive
			}
		} else {
			(item as? NSMenuItem)?.title = hideCommand
			if let toolbarItem = item as? NSToolbarItem, let button = toolbarItem.view as? NSButton {
				toolbarItem.toolTip = hideCommand
				button.image = Assets.Images.filterInactive
			}
		}

		return true
	}

	// MARK: - Misc.

	func goToNextUnreadInTimeline(wrappingToTop wrapping: Bool) {

		guard let timelineViewController = currentTimelineViewController else {
			return
		}

		if timelineViewController.canGoToNextUnread(wrappingToTop: wrapping) {
			timelineViewController.goToNextUnread(wrappingToTop: wrapping)
			makeTimelineViewFirstResponder()
		}
	}

	func makeTimelineViewFirstResponder() {
		guard let window, let timelineViewController = currentTimelineViewController, timelineViewController.isViewLoaded, let tableView = timelineViewController.tableView else {
			return
		}
		window.makeFirstResponderUnlessDescendantIsFirstResponder(tableView)
	}

	func updateWindowTitle() {
		guard timelineSourceMode != .search else {
			let localizedLabel = NSLocalizedString("Search: %@", comment: "Search")
			window?.title = NSString.localizedStringWithFormat(localizedLabel as NSString, searchString ?? "") as String
			window?.subtitle = ""
			detailViewController?.setCollectionTitle(NSLocalizedString("Search Results", comment: "Search Results header"))
			return
		}

		func setSubtitle(_ count: Int) {
			guard AppDefaults.unreadCountDisplay == .count else {
				window?.subtitle = ""
				return
			}
			let localizedLabel = NSLocalizedString("%d unread", comment: "Unread")
			let formattedLabel = NSString.localizedStringWithFormat(localizedLabel as NSString, count)
			window?.subtitle = formattedLabel as String
		}

		guard let selectedObjects = selectedObjectsInSidebar(), selectedObjects.count > 0 else {
			window?.title = appName
			setSubtitle(AccountManager.shared.unreadCount)
			detailViewController?.setCollectionTitle(NSLocalizedString("All Articles", comment: "Default timeline title"))
			return
		}

		guard selectedObjects.count == 1 else {
			let multipleTitle = NSLocalizedString("Multiple", comment: "Multiple")
			window?.title = multipleTitle
			detailViewController?.setCollectionTitle(multipleTitle)
			let unreadCount = selectedObjects.reduce(0, { result, selectedObject in
				if let unreadCountProvider = selectedObject as? UnreadCountProvider {
					return result + unreadCountProvider.unreadCount
				} else {
					return result
				}
			})
			setSubtitle(unreadCount)

			return
		}

		if let displayNameProvider = currentFeedOrFolder as? DisplayNameProvider {
			window?.title = displayNameProvider.nameForDisplay
			detailViewController?.setCollectionTitle(displayNameProvider.nameForDisplay)
			if let unreadCountProvider = currentFeedOrFolder as? UnreadCountProvider {
				setSubtitle(unreadCountProvider.unreadCount)
			}
		}
	}

	func startArticleExtractorForCurrentLink() {
		if let link = currentLink, let extractor = ArticleExtractor(link, delegate: self) {
			extractor.process()
			articleExtractor = extractor
			detailViewController?.setExtracting(true)
		}
	}

	func restoreSplitViewState(from state: MainWindowState) {
		if state.splitViewWidths.count == 3 {
			rememberedStandardLayoutWidths = state.splitViewWidths
		}
		rememberedColumnLayoutTimelineHeight = state.columnLayoutTimelineHeight

		// Synchronize `layoutMode` (and TimelineHeaderView / DetailView visibility) with the restored
		// 2-pane vs 3-pane geometry so launching directly into 3-pane mode never shows Management-mode header metrics.
		let restoredDetailVisible = (state.splitViewWidths.count == 3 && state.splitViewWidths[2] > 100)
		let targetMode: MainWindowLayoutMode = restoredDetailVisible ? .reading : .management
		applyLayoutMode(targetMode, animated: false)
		applyRememberedGeometry()
		sidebarSplitViewItem?.isCollapsed = state.isSidebarHidden
		timelineContainerViewController?.setSidebarCollapsed(state.isSidebarHidden)
	}

	/// Restore main window split view using legacy state restoration data.
	///
	/// TODO: Delete this for NetNewsWire 7.
	func restoreLegacySplitViewState(from state: [AnyHashable: Any]) {
		guard let splitView = splitViewController?.splitView,
			  let widths = state[MainWindowController.mainWindowWidthsStateKey] as? [Int],
			  widths.count == 3,
			  let window = window else {
			return
		}

		let windowWidth = Int(floor(window.frame.width))
		let dividerThickness: Int = Int(splitView.dividerThickness)
		let sidebarWidth: Int = widths[0]
		let timelineWidth: Int = widths[1]

		// Make sure the detail view has its minimum thickness, at least.
		if windowWidth < sidebarWidth + dividerThickness + timelineWidth + dividerThickness + Self.detailViewMinimumWidth {
			return
		}

		rememberedStandardLayoutWidths = widths
		let restoredDetailVisible = widths[2] > 100
		applyLayoutMode(restoredDetailVisible ? .reading : .management, animated: false)
		applyRememberedGeometry()

		let isSidebarHidden = state[UserInfoKey.isSidebarHidden] as? Bool ?? false

		if !(sidebarSplitViewItem?.isCollapsed ?? false) && isSidebarHidden {
			sidebarSplitViewItem?.isCollapsed = true
		}
		timelineContainerViewController?.setSidebarCollapsed(sidebarSplitViewItem?.isCollapsed ?? false)
	}

	func buildToolbarButton(_ itemIdentifier: NSToolbarItem.Identifier, _ title: String, _ image: NSImage, _ selector: String) -> NSToolbarItem {
		let toolbarItem = RSToolbarItem(itemIdentifier: itemIdentifier)
		toolbarItem.autovalidates = true

		let button = NSButton()
		button.bezelStyle = .texturedRounded
		button.image = image
		button.imageScaling = .scaleProportionallyDown
		button.action = Selector((selector))

		toolbarItem.view = button
		toolbarItem.toolTip = title
		toolbarItem.label = title
		// A menu form representation keeps view-based items working in the toolbar's Text Only mode and overflow menu.
		toolbarItem.menuFormRepresentation = NSMenuItem(title: title, action: Selector((selector)), keyEquivalent: "")
		return toolbarItem
	}

	func buildNewSidebarItemMenu() -> NSMenu {
		let menu = NSMenu()

		let newFeedItem = NSMenuItem()
		newFeedItem.title = NSLocalizedString("New Feed…", comment: "Command")
		newFeedItem.action = #selector(AppDelegate.showAddFeedWindow(_:))
		menu.addItem(newFeedItem)

		let saveReadLaterItem = NSMenuItem()
		saveReadLaterItem.title = NSLocalizedString("Save Link to Read Later…", comment: "Command")
		saveReadLaterItem.action = #selector(AppDelegate.showSaveReadLaterWindow(_:))
		menu.addItem(saveReadLaterItem)

		let newFolderFeedItem = NSMenuItem()
		newFolderFeedItem.title = NSLocalizedString("New Folder…", comment: "Command")
		newFolderFeedItem.action = #selector(AppDelegate.showAddFolderWindow(_:))
		menu.addItem(newFolderFeedItem)

		return menu
	}

	func updateArticleThemeMenu() {
		guard let toolbarItem = window?.toolbar?.existingItem(withIdentifier: .articleThemeMenu) as? NSMenuToolbarItem else {
			return
		}
		toolbarItem.menu = ArticleThemesManager.shared.makeArticleThemeMenu()
	}

	// MARK: - Status Bar

	/// The status bar, when showing, takes the place of the detail view’s floating link overlay and the sidebar’s progress view.
	func updateStatusBarVisibility() {
		let showStatusBar = AppDefaults.showStatusBar
		mainWindowContentViewController.isStatusBarHidden = !showStatusBar
		detailViewController?.showsMouseoverLinkOverlay = !showStatusBar
		sidebarViewController?.showsProgressView = !showStatusBar
	}

	func updateStatusBarLink() {
		mainWindowContentViewController.statusBarView.link = mouseoverLink ?? currentLink
	}

	/// Tracks the sidebar divider in the status bar and keeps the toolbar separator aligned when the sidebar collapses.
	/// Call after the split view controller is replaced.
	func observeSplitViewForStatusBar() {
		NotificationCenter.default.removeObserver(self, name: NSSplitView.didResizeSubviewsNotification, object: nil)
		if let splitView = splitViewController?.splitView {
			NotificationCenter.default.addObserver(self, selector: #selector(handleSplitViewDidResizeSubviews(_:)), name: NSSplitView.didResizeSubviewsNotification, object: splitView)
		}
		sidebarCollapseObservation?.invalidate()
		sidebarCollapseObservation = sidebarSplitViewItem?.observe(\.isCollapsed, options: [.old, .new]) { [weak self] _, change in
			guard change.oldValue != change.newValue else {
				return
			}
			let isCollapsed = change.newValue ?? false
			Task { @MainActor [weak self] in
				guard let self, self.sidebarSplitViewItem?.isCollapsed == isCollapsed else {
					return
				}
				self.timelineContainerViewController?.setSidebarCollapsed(isCollapsed)
				self.updateToolbarForSidebarCollapseState(isCollapsed: isCollapsed)
				self.updateTimelineMinimumThicknessForToolbar(didToggleSidebarCollapse: true)
			}
		}
		timelineContainerViewController?.setSidebarCollapsed(sidebarSplitViewItem?.isCollapsed ?? false)
		updateToolbarForSidebarCollapseState(isCollapsed: sidebarSplitViewItem?.isCollapsed ?? false)
		updateTimelineMinimumThicknessForToolbar()
		updateStatusBarSidebarDivider()
	}

	/// Swaps the `.search` toolbar item in place between a compact magnifying-glass button
	/// and an expanded `NSSearchToolbarItem` without modifying the user's saved toolbar layout.
	func setSearchFieldExpanded(_ expanded: Bool) {
		guard isSearchFieldExpanded != expanded else {
			return
		}
		guard let toolbar = window?.toolbar,
			  let searchIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .search }) else {
			isSearchFieldExpanded = expanded
			return
		}

		let previousAutosave = toolbar.autosavesConfiguration
		isRelocatingSidebarToolbarItems = true
		toolbar.autosavesConfiguration = false
		defer {
			toolbar.autosavesConfiguration = previousAutosave
			isRelocatingSidebarToolbarItems = false
		}

		isSearchFieldExpanded = expanded
		toolbar.removeItem(at: searchIndex)
		toolbar.insertItem(withItemIdentifier: .search, at: searchIndex)
		toolbar.validateVisibleItems()
	}

	/// Keeps sidebar toolbar items (Refresh, Add) visible in the leading navigational area when
	/// the sidebar collapses so they do not overflow into `>>` or collapse the Search field.
	func updateToolbarForSidebarCollapseState(isCollapsed: Bool) {
		guard let toolbar = window?.toolbar, !isRelocatingSidebarToolbarItems else {
			return
		}
		guard let separatorIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .sidebarTrackingSeparator }) else {
			return
		}

		let previousAutosave = toolbar.autosavesConfiguration
		isRelocatingSidebarToolbarItems = true
		toolbar.autosavesConfiguration = false
		defer {
			toolbar.autosavesConfiguration = previousAutosave
			isRelocatingSidebarToolbarItems = false
		}

		if isCollapsed {
			guard relocatedSidebarToolbarItemIdentifiers.isEmpty else {
				return
			}
			let excludedIdentifiers: Set<NSToolbarItem.Identifier> = [.toggleSidebar, .space, .flexibleSpace, .sidebarTrackingSeparator]
			let leadingEntries = toolbar.items.prefix(separatorIndex).enumerated().filter { !excludedIdentifiers.contains($0.element.itemIdentifier) }
			guard !leadingEntries.isEmpty else {
				return
			}

			let identifiersToMove = leadingEntries.map(\.element.itemIdentifier)
			relocatedSidebarToolbarItemIdentifiers = identifiersToMove

			for (index, _) in leadingEntries.reversed() {
				toolbar.removeItem(at: index)
			}

			guard let newSeparatorIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .sidebarTrackingSeparator }) else {
				return
			}

			for (offset, identifier) in identifiersToMove.enumerated() {
				let insertIndex = newSeparatorIndex + 1 + offset
				toolbar.insertItem(withItemIdentifier: identifier, at: insertIndex)
				if insertIndex < toolbar.items.count {
					toolbar.items[insertIndex].isNavigational = true
				}
			}
			toolbar.validateVisibleItems()
		} else {
			guard !relocatedSidebarToolbarItemIdentifiers.isEmpty else {
				return
			}
			let identifiersToRestore = relocatedSidebarToolbarItemIdentifiers
			relocatedSidebarToolbarItemIdentifiers = []

			for identifier in identifiersToRestore {
				if let currentIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == identifier }) {
					toolbar.removeItem(at: currentIndex)
				}
			}

			guard let newSeparatorIndex = toolbar.items.firstIndex(where: { $0.itemIdentifier == .sidebarTrackingSeparator }) else {
				return
			}

			for (offset, identifier) in identifiersToRestore.enumerated() {
				let insertIndex = newSeparatorIndex + offset
				toolbar.insertItem(withItemIdentifier: identifier, at: insertIndex)
				if insertIndex < toolbar.items.count {
					toolbar.items[insertIndex].isNavigational = false
				}
			}
			toolbar.validateVisibleItems()
		}
	}

	@objc func handleSplitViewDidResizeSubviews(_ notification: Notification) {
		updateTimelineMinimumThicknessForToolbar()
		updateStatusBarSidebarDivider()
	}

	func timelineToolbarItemCount() -> Int {
		guard let items = window?.toolbar?.items else {
			return 2
		}
		guard let timelineSeparatorIndex = items.firstIndex(where: { $0.itemIdentifier == .timelineTrackingSeparator }) else {
			return 0
		}
		let startIndex: Int
		if let sidebarSeparatorIndex = items.firstIndex(where: { $0.itemIdentifier == .sidebarTrackingSeparator }), sidebarSeparatorIndex < timelineSeparatorIndex {
			startIndex = sidebarSeparatorIndex + 1
		} else {
			startIndex = 0
		}
		let spaceIdentifiers: Set<NSToolbarItem.Identifier> = [.space, .flexibleSpace, .toggleSidebar]
		return items[startIndex..<timelineSeparatorIndex].filter { !$0.isHidden && !spaceIdentifiers.contains($0.itemIdentifier) }.count
	}

	func requiredTimelineMinimumWidthForToolbar(isSidebarCollapsed: Bool) -> CGFloat {
		let itemCount = timelineToolbarItemCount()
		let itemsWidth = CGFloat(itemCount) * Self.toolbarItemApproximateWidth
		if isSidebarCollapsed {
			return Self.collapsedSidebarToolbarBaseWidth + itemsWidth
		}
		return max(Self.timelineMinimumWidth, 140 + itemsWidth)
	}

	/// Ensures the timeline pane is wide enough for its toolbar section so `timelineTrackingSeparator`
	/// stays aligned with the split view divider — especially when the sidebar collapses and the
	/// traffic lights + toggle-sidebar button move into the timeline's titlebar area.
	func updateTimelineMinimumThicknessForToolbar(didToggleSidebarCollapse: Bool = false) {
		guard timelineLayout == .standard,
			  layoutMode != .focus, layoutTransitionID == nil,
			  !isUpdatingTimelineMinimumThickness,
			  let splitView = splitViewController?.splitView,
			  let sidebarItem = sidebarSplitViewItem,
			  let timelineItem = timelineSplitViewItem,
			  splitView.arrangedSubviews.count == 3 else {
			return
		}

		isUpdatingTimelineMinimumThickness = true
		defer {
			isUpdatingTimelineMinimumThickness = false
		}

		let isCollapsed = sidebarItem.isCollapsed
		let dividerThickness = splitView.dividerThickness
		let sidebarWidth = isCollapsed ? 0.0 : splitView.arrangedSubviews[0].frame.width
		let detailMinX = splitView.arrangedSubviews[2].frame.minX
		let visibleTimelineWidth = isCollapsed
			? (detailMinX - dividerThickness)
			: (detailMinX - sidebarWidth - dividerThickness * 2)

		if !isCollapsed && !didToggleSidebarCollapse && visibleTimelineWidth > 0 {
			lastExpandedTimelineWidth = visibleTimelineWidth
		}

		let desiredMin = requiredTimelineMinimumWidthForToolbar(isSidebarCollapsed: isCollapsed)
		let availableWidth = splitView.bounds.width
		let maxAllowed: CGFloat
		if availableWidth > 0 {
			let reservedOutsideTimeline = CGFloat(Self.detailViewMinimumWidth) + dividerThickness + (isCollapsed ? 0 : (sidebarWidth + dividerThickness))
			maxAllowed = max(Self.timelineMinimumWidth, availableWidth - reservedOutsideTimeline)
		} else {
			maxAllowed = desiredMin
		}
		let targetMinimumThickness = min(desiredMin, maxAllowed)

		if didToggleSidebarCollapse {
			if isCollapsed {
				if let expandedWidth = lastExpandedTimelineWidth, expandedWidth < targetMinimumThickness {
					timelineWidthBeforeSidebarCollapse = expandedWidth
				} else {
					timelineWidthBeforeSidebarCollapse = nil
				}
				timelineItem.minimumThickness = targetMinimumThickness
				DispatchQueue.main.async { [weak self] in
					self?.alignCollapsedTimelineDividerIfNeeded()
				}
			} else {
				timelineItem.minimumThickness = targetMinimumThickness
				if let savedWidth = timelineWidthBeforeSidebarCollapse {
					timelineWidthBeforeSidebarCollapse = nil
					DispatchQueue.main.async { [weak self] in
						self?.restoreExpandedTimelineWidthIfNeeded(savedWidth)
					}
				}
			}
		} else {
			if timelineItem.minimumThickness != targetMinimumThickness {
				timelineItem.minimumThickness = targetMinimumThickness
			}
			if isCollapsed && availableWidth > 0 && visibleTimelineWidth > 0 && visibleTimelineWidth < targetMinimumThickness - 1 {
				splitView.setPosition(targetMinimumThickness, ofDividerAt: 1)
			}
		}
	}

	func alignCollapsedTimelineDividerIfNeeded() {
		guard timelineLayout == .standard,
			  layoutMode != .focus, layoutTransitionID == nil,
			  let splitView = splitViewController?.splitView,
			  let sidebarItem = sidebarSplitViewItem,
			  sidebarItem.isCollapsed,
			  let timelineItem = timelineSplitViewItem,
			  splitView.arrangedSubviews.count == 3 else {
			return
		}
		let target = timelineItem.minimumThickness
		let currentDividerPosition = splitView.arrangedSubviews[2].frame.minX - splitView.dividerThickness
		if splitView.bounds.width > 0 && currentDividerPosition < target - 1 {
			splitView.setPosition(target, ofDividerAt: 1)
		}
	}

	func restoreExpandedTimelineWidthIfNeeded(_ savedWidth: CGFloat) {
		guard timelineLayout == .standard,
			  layoutMode != .focus, layoutTransitionID == nil,
			  let splitView = splitViewController?.splitView,
			  let sidebarItem = sidebarSplitViewItem,
			  !sidebarItem.isCollapsed,
			  splitView.arrangedSubviews.count == 3 else {
			return
		}
		let sidebarWidth = splitView.arrangedSubviews[0].frame.width
		let targetWidth = max(savedWidth, timelineSplitViewItem?.minimumThickness ?? Self.timelineMinimumWidth)
		splitView.setPosition(sidebarWidth + splitView.dividerThickness + targetWidth, ofDividerAt: 1)
	}

	func updateStatusBarSidebarDivider() {
		let statusBarView = mainWindowContentViewController.statusBarView
		guard let sidebarSplitViewItem, !sidebarSplitViewItem.isCollapsed, let splitView = splitViewController?.splitView, let sidebarPane = splitView.arrangedSubviews.first else {
			statusBarView.sidebarDividerPosition = nil
			return
		}
		// Use the split view’s sidebar pane, not the sidebar view: while the sidebar slides in,
		// the sidebar view’s position lags a step behind the pane and isn’t updated after the last resize.
		let dividerPositionInStatusBar = statusBarView.convert(NSPoint(x: sidebarPane.frame.maxX, y: 0), from: splitView)

		// Starting with macOS 26, the content beside the sidebar extends under it, and the divider is a hairline
		// at the sidebar’s trailing edge. Before that, the divider follows the sidebar.
		let arrangedSubviews = splitView.arrangedSubviews
		if arrangedSubviews.count > 1 {
			let contentExtendsUnderSidebar = arrangedSubviews[1].frame.minX < sidebarPane.frame.maxX
			let hairline = 1 / (window?.backingScaleFactor ?? 1)
			statusBarView.sidebarDividerLineOffset = contentExtendsUnderSidebar ? -hairline : 0
			statusBarView.sidebarDividerLineWidth = contentExtendsUnderSidebar ? hairline : splitView.dividerThickness
		}
		statusBarView.sidebarDividerPosition = dividerPositionInStatusBar.x
	}
}
