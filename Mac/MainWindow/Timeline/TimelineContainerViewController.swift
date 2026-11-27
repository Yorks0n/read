//
//  TimelineContainerViewController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 2/14/19.
//  Copyright © 2019 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import RSCore
import Account
import Articles
import Images

@MainActor protocol TimelineContainerViewControllerDelegate: AnyObject {
	func timelineSelectionDidChange(_: TimelineContainerViewController, articles: [Article]?, mode: TimelineSourceMode)
	func timelineRequestedFeedSelection(_: TimelineContainerViewController, feed: Feed)
	func timelineInvalidatedRestorationState(_: TimelineContainerViewController)
	func timelineDidActivateArticle(_: TimelineContainerViewController, article: Article)
	func timelineReadFilterDidChange(_: TimelineContainerViewController, isFiltered: Bool)
	func timelineRequestedQuickFind(_: TimelineContainerViewController)
}

final class TimelineContainerViewController: NSViewController {

	@IBOutlet var viewOptionsPopUpButton: NSPopUpButton!
	@IBOutlet var readFilteredButton: NSButton!
	@IBOutlet var headerSeparator: NSBox?
	@IBOutlet var containerViewTopToHeaderConstraint: NSLayoutConstraint?
	@IBOutlet var containerView: TimelineContainerView!

	private let backgroundSurfaceView = DynamicSurfaceView(color: DesignTokens.Colors.surfaceCanvas)
	private let headerView = TimelineHeaderView()
	private var isMarkingAllAsRead = false
	private var containerViewTopToRillinkHeaderConstraint: NSLayoutConstraint?
	private lazy var containerViewTopToViewConstraint = containerView.topAnchor.constraint(equalTo: view.topAnchor)

	private var layout = AppDefaults.timelineLayout {
		didSet {
			if layout != oldValue {
				layoutDidChange()
			}
		}
	}

	private(set) var isManagementMode = true

	func setManagementMode(_ management: Bool, animated: Bool) {
		guard isManagementMode != management else {
			return
		}
		isManagementMode = management
		applyManagementMode(animated: animated)
	}

	var currentTimelineViewController: TimelineViewController? {
		didSet {
			let view = currentTimelineViewController?.view
			if containerView.contentView === view {
				return
			}
			containerView.contentView = view
			view?.window?.recalculateKeyViewLoop()
		}
	}

	var windowState: TimelineWindowState? {
		currentTimelineViewController?.windowState
	}

	/// This window’s sort. Both timelines (regular and search) follow it.
	private(set) var sortParameters = TimelineContainerViewController.seedSortParameters {
		didSet {
			if sortParameters == oldValue {
				return
			}
			regularTimelineViewController.sortParameters = sortParameters
			searchTimelineViewController.sortParameters = sortParameters
			refreshHeader()
			delegate?.timelineInvalidatedRestorationState(self)
		}
	}

	weak var delegate: TimelineContainerViewControllerDelegate?
	var onRequestToggleSidebar: (() -> Void)?

	var isReadFiltered: Bool? {
		guard let currentTimelineViewController = currentTimelineViewController, mode(for: currentTimelineViewController) == .regular else {
			return nil
		}
		return regularTimelineViewController.isReadFiltered
	}

	var isCleanUpAvailable: Bool {
		guard let currentTimelineViewController = currentTimelineViewController, mode(for: currentTimelineViewController) == .regular else {
			return false
		}
		return regularTimelineViewController.isCleanUpAvailable
	}

	lazy var regularTimelineViewController: TimelineViewController = {
		let viewController = TimelineViewController(delegate: self)
		viewController.sortParameters = sortParameters
		viewController.layout = layout
		viewController.setManagementMode(isManagementMode, animated: false)
		return viewController
	}()

	private lazy var searchTimelineViewController: TimelineViewController = {
		let viewController = TimelineViewController(delegate: self)
		viewController.showsSearchResults = true
		viewController.sortParameters = sortParameters
		viewController.layout = layout
		viewController.setManagementMode(isManagementMode, animated: false)
		return viewController
	}()

	convenience init() {
		self.init(nibName: "TimelineContainerView", bundle: nil)
	}

	override func viewDidLoad() {
		super.viewDidLoad()

		view.wantsLayer = true
		installRillinkHeaderView()

		setRepresentedObjects(nil, mode: .regular)
		showTimeline(for: .regular)
		applyManagementMode(animated: false)
		refreshHeader()

		NotificationCenter.default.addObserver(self, selector: #selector(handleUserDefaultsDidChange(_:)), name: UserDefaults.didChangeNotification, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleArchiveStorageDidChange(_:)), name: .archiveStorageDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleTimelineDensityDidChange(_:)), name: .timelineDensityDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleDisplayNameDidChange(_:)), name: .DisplayNameDidChange, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleTimelineReadFilterDidChange(_:)), name: .timelineReadFilterDidChange, object: nil)
	}

	override func viewDidLayout() {
		super.viewDidLayout()
		updateSurfaceBackgroundColor()
	}

	// MARK: - Notifications

	@objc nonisolated func handleUserDefaultsDidChange(_ note: Notification) {
		Task { @MainActor in
			self.userDefaultsDidChange()
		}
	}

	private func userDefaultsDidChange() {
		layout = AppDefaults.timelineLayout
	}

	@objc private func handleArchiveStorageDidChange(_ note: Notification) {
		refreshHeader()
	}

	@objc private func handleTimelineDensityDidChange(_ note: Notification) {
		refreshHeader()
	}

	@objc private func handleDisplayNameDidChange(_ note: Notification) {
		refreshHeader()
	}

	@objc private func handleTimelineReadFilterDidChange(_ note: Notification) {
		refreshHeader()
		delegate?.timelineReadFilterDidChange(self, isFiltered: AppDefaults.timelineReadFilterEnabled)
	}

	// MARK: - API

	func sortBy(key: ArticleSortKey) {
		if key == sortParameters.key {
			return
		}
		sortParameters = ArticleSortParameters(key: key, direction: key.firstDirection)
	}

	func setSortDirection(_ direction: ComparisonResult) {
		sortParameters = sortParameters.withDirection(direction)
	}

	func setRepresentedObjects(_ objects: [AnyObject]?, mode: TimelineSourceMode) {
		let vc = timelineViewController(for: mode)
		vc.sourceFilter = .all
		vc.representedObjects = objects
		refreshHeader()
	}

	func showTimeline(for mode: TimelineSourceMode) {
		currentTimelineViewController = timelineViewController(for: mode)
		refreshHeader()
	}

	func regularTimelineViewControllerHasRepresentedObjects(_ representedObjects: [AnyObject]?) -> Bool {
		if representedObjects == nil && regularTimelineViewController.representedObjects == nil {
			return true
		}
		guard let currentObjects = regularTimelineViewController.representedObjects, let representedObjects = representedObjects else {
			return false
		}
		if currentObjects.count != representedObjects.count {
			return false
		}
		for object in representedObjects {
			if currentObjects.firstIndex(where: { $0 === object }) == nil {
				return false
			}
		}
		return true
	}

	func cleanUp() {
		regularTimelineViewController.cleanUp()
	}

	func toggleReadFilter() {
		regularTimelineViewController.toggleReadFilter()
	}

	func flushDeferredReadRemovalsIfNeeded() {
		regularTimelineViewController.flushDeferredReadRemovalsIfNeeded()
	}

	func setSidebarCollapsed(_ collapsed: Bool) {
		headerView.setSidebarCollapsed(collapsed)
	}

	var quickFindButton: NSButton { headerView.quickFindButton }

	// MARK: State Restoration

	func restoreState(from state: TimelineWindowState?) {
		guard let state else {
			return
		}
		if let savedSortParameters = state.sortParameters {
			sortParameters = savedSortParameters
		}
		regularTimelineViewController.restoreState(from: state)
		refreshHeader()
	}

	func restoreLegacyState(from state: [AnyHashable: Any]) {
		regularTimelineViewController.restoreLegacyState(from: state)
		refreshHeader()
	}

	func fitTimelineToVisibleWidth() {
		regularTimelineViewController.fitTableViewToVisibleWidthInStandardLayout(forceRowRelayout: true)
		searchTimelineViewController.fitTableViewToVisibleWidthInStandardLayout(forceRowRelayout: true)
	}
}

extension TimelineContainerViewController: TimelineDelegate {

	func timelineArticlesDidChange(_ timelineViewController: TimelineViewController) {
		if timelineViewController === currentTimelineViewController {
			updateMarkAllAsReadButton()
		}
	}

	func timelineSelectionDidChange(_ timelineViewController: TimelineViewController, selectedArticles: [Article]?) {
		delegate?.timelineSelectionDidChange(self, articles: selectedArticles, mode: mode(for: timelineViewController))
		refreshHeader()
	}

	func timelineRequestedFeedSelection(_: TimelineViewController, feed: Feed) {
		delegate?.timelineRequestedFeedSelection(self, feed: feed)
	}

	func timelineInvalidatedRestorationState(_: TimelineViewController) {
		delegate?.timelineInvalidatedRestorationState(self)
	}

	func timelineRequestedSortChange(_: TimelineViewController, parameters: ArticleSortParameters) {
		sortParameters = parameters
	}

	func timelineDidActivateArticle(_: TimelineViewController, article: Article) {
		delegate?.timelineDidActivateArticle(self, article: article)
	}
}

private extension TimelineContainerViewController {

	func installRillinkHeaderView() {
		// Hide legacy XIB chrome controls cleanly while keeping outlets intact.
		viewOptionsPopUpButton?.isHidden = true
		readFilteredButton?.isHidden = true
		headerSeparator?.isHidden = true
		containerViewTopToHeaderConstraint?.isActive = false

		headerView.translatesAutoresizingMaskIntoConstraints = false
		headerView.onToggleSidebarClicked = { [weak self] in
			self?.onRequestToggleSidebar?()
		}
		headerView.onSearchClicked = { [weak self] in
			guard let self else {
				return
			}
			self.delegate?.timelineRequestedQuickFind(self)
		}
		headerView.onMarkAllAsRead = { [weak self] in
			self?.markDisplayedArticlesAsRead()
		}
		headerView.onToggleUnreadFilter = { [weak self] in
			self?.toggleReadFilter()
		}
		headerView.onSelectDensity = { density in
			AppDefaults.timelineDensity = density
		}
		headerView.onSelectSourceFilter = { [weak self] filter in
			self?.currentTimelineViewController?.sourceFilter = filter
		}
		headerView.onSelectSortKey = { [weak self] key in
			self?.sortBy(key: key)
		}
		headerView.onSelectSortDirection = { [weak self] direction in
			self?.setSortDirection(direction)
		}
		headerView.onEmptyTrash = { [weak self] in
			self?.confirmAndEmptyTrash()
		}

		// Re-anchor containerView to safeAreaLayoutGuide so macOS 26's floating sidebar never offsets
		// the list relative to TimelineHeaderView.
		for constraint in view.constraints where constraint.firstItem === containerView || constraint.secondItem === containerView {
			if constraint.firstAttribute == .leading || constraint.firstAttribute == .trailing || constraint.firstAttribute == .top {
				constraint.isActive = false
			}
		}

		view.wantsLayer = true
		view.layer?.backgroundColor = nil
		backgroundSurfaceView.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(backgroundSurfaceView, positioned: .below, relativeTo: view.subviews.first)

		view.addSubview(headerView)
		let topConstraint = containerView.topAnchor.constraint(equalTo: headerView.bottomAnchor)
		containerViewTopToRillinkHeaderConstraint = topConstraint

		NSLayoutConstraint.activate([
			backgroundSurfaceView.topAnchor.constraint(equalTo: view.topAnchor),
			backgroundSurfaceView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			backgroundSurfaceView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			backgroundSurfaceView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

			headerView.topAnchor.constraint(equalTo: view.topAnchor),
			headerView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
			headerView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
			containerView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
			containerView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
			topConstraint
		])
	}

	func applyManagementMode(animated: Bool) {
		headerView.setManagementMode(isManagementMode, animated: animated)
		regularTimelineViewController.setManagementMode(isManagementMode, animated: animated)
		searchTimelineViewController.setManagementMode(isManagementMode, animated: animated)
		updateSurfaceBackgroundColor(animated: animated)
	}

	func updateSurfaceBackgroundColor(animated: Bool = false) {
		let bg = isManagementMode ? DesignTokens.Colors.surfaceCanvas : DesignTokens.Colors.surfaceListPane
		backgroundSurfaceView.setFillColor(
			bg,
			animated: animated,
			duration: Motion.layoutTransition,
			timingFunction: Motion.easeLayout
		)
	}

	func refreshHeader() {
		guard isViewLoaded else {
			return
		}

		let represented = currentTimelineViewController?.representedObjects
		let singleObject = represented?.count == 1 ? represented?.first : nil

		let title: String
		let icon: IconImage?
		if currentTimelineViewController === searchTimelineViewController {
			title = NSLocalizedString("Search Results", comment: "Search Results header")
			icon = Assets.Images.searchFeed
		} else if let displayName = singleObject as? DisplayNameProvider {
			title = displayName.nameForDisplay
			icon = (singleObject as? SmallIconProvider)?.smallIcon
		} else if let represented, represented.count > 1 {
			title = NSLocalizedString("Multiple Sources", comment: "Multiple selected sources")
			icon = nil
		} else {
			title = NSLocalizedString("All Articles", comment: "Default timeline title")
			icon = Assets.Images.allArticlesFeed
		}

		let isUnreadCollection = (singleObject as AnyObject?) === SmartFeedsController.shared.unreadFeed
		let isAllArticlesCollection = (singleObject as AnyObject?) === SmartFeedsController.shared.allArticlesFeed
		let isArchiveCollection = (singleObject as AnyObject?) === SmartFeedsController.shared.archiveFeed
		let isTrashCollection = (singleObject as AnyObject?) === SmartFeedsController.shared.trashFeed

		let showsSourceFilters = isUnreadCollection || isAllArticlesCollection || isArchiveCollection

		// Contextual subtitle strictly for Trash retention (no disk size display anywhere).
		var contextText: String?
		var showsEmptyTrash = false
		if isTrashCollection {
			let period = TrashRetentionManager.shared.retentionPeriod
			if period == .never {
				contextText = NSLocalizedString("Deleted items stay in Trash until emptied", comment: "Trash never auto-delete note")
			} else {
				contextText = String(format: NSLocalizedString("Items are automatically deleted after %d days", comment: "Trash retention note"), period.rawValue)
			}
			showsEmptyTrash = regularTimelineViewController.articleCount > 0
		}

		let showsUnreadFilter = (currentTimelineViewController === regularTimelineViewController) && !isUnreadCollection && !isTrashCollection && (regularTimelineViewController.isReadFiltered != nil)
		let isFiltered = regularTimelineViewController.isReadFiltered ?? false

		headerView.configure(
			title: title,
			icon: icon,
			showsSourceFilters: showsSourceFilters,
			activeSourceFilter: currentTimelineViewController?.sourceFilter ?? .all,
			contextText: contextText,
			showsEmptyTrashButton: showsEmptyTrash,
			isUnreadFiltered: isFiltered,
			showsUnreadFilterControl: showsUnreadFilter,
			sortParameters: sortParameters,
			density: AppDefaults.timelineDensity
		)
		updateMarkAllAsReadButton()
	}

	func updateMarkAllAsReadButton() {
		let canMark = !isMarkingAllAsRead && currentTimelineViewController?.canMarkAllAsRead(displayedArticlesOnly: true) == true
		headerView.setCanMarkAllAsRead(canMark)
	}

	func markDisplayedArticlesAsRead() {
		guard !isMarkingAllAsRead, let currentTimelineViewController else {
			return
		}
		isMarkingAllAsRead = true
		updateMarkAllAsReadButton()
		currentTimelineViewController.markAllAsRead(displayedArticlesOnly: true) { [weak self] in
			self?.isMarkingAllAsRead = false
			self?.updateMarkAllAsReadButton()
		}
	}

	func confirmAndEmptyTrash() {
		guard let window = view.window else {
			return
		}
		let alert = NSAlert()
		alert.messageText = NSLocalizedString("Empty Trash?", comment: "Empty Trash confirmation title")
		alert.informativeText = NSLocalizedString("All items in Trash will be permanently deleted from this Mac and iCloud.", comment: "Empty Trash confirmation message")
		alert.alertStyle = .warning
		alert.addButton(withTitle: NSLocalizedString("Empty Trash", comment: "Empty Trash button"))
		alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel button"))
		alert.beginSheetModal(for: window) { [weak self] response in
			guard response == .alertFirstButtonReturn else {
				return
			}
			Task { @MainActor in
				do {
					_ = try await TrashRetentionManager.shared.emptyTrash()
					self?.regularTimelineViewController.cleanUp()
					self?.refreshHeader()
				} catch {
					NSApplication.shared.presentError(error)
				}
			}
		}
	}

	func timelineViewController(for mode: TimelineSourceMode) -> TimelineViewController {
		switch mode {
		case .regular:
			return regularTimelineViewController
		case .search:
			return searchTimelineViewController
		}
	}

	func mode(for timelineViewController: TimelineViewController) -> TimelineSourceMode {
		if timelineViewController === regularTimelineViewController {
			return .regular
		} else if timelineViewController === searchTimelineViewController {
			return .search
		}
		assertionFailure("Expected timelineViewController to match either regular or search timelineViewController.")
		return .regular
	}

	static var seedSortParameters: ArticleSortParameters {
		if AppDefaults.timelineGroupByFeed {
			return ArticleSortParameters(key: .feed, direction: .orderedAscending)
		}
		return ArticleSortParameters(key: .date, direction: AppDefaults.timelineSortDirection)
	}

	func layoutDidChange() {
		regularTimelineViewController.layout = layout
		searchTimelineViewController.layout = layout
		let isHeaderHidden = layout == .column
		headerView.isHidden = isHeaderHidden
		containerViewTopToRillinkHeaderConstraint?.isActive = !isHeaderHidden
		containerViewTopToViewConstraint.isActive = isHeaderHidden
	}
}
