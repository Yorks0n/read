//
//  AppDefaults+iOS.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 9/22/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import RSCore
import UIKit
import os
import Account
import Articles
import Images

extension AppDefaults.Key {
	static let refreshClearsReadArticles = "refreshClearsReadArticles"
	static let articleFullscreenAvailable = "articleFullscreenAvailable"
	static let articleFullscreenEnabled = "articleFullscreenEnabled"
	static let confirmMarkAllAsRead = "confirmMarkAllAsRead"
	static let showPreviewInTimelineContextMenu = "showPreviewInTimelineContextMenu"
	static let articleSwipeNavigationEnabled = "articleSwipeNavigationEnabled"
	static let lastRefresh = "lastRefresh"
	static let useSystemBrowser = "useSystemBrowser"
	static let hideReadFeeds = "hideReadFeeds"
	static let isShowingExtractedArticle = "isShowingExtractedArticle"
	static let articleWindowScrollY = "articleWindowScrollY"
	static let expandedContainers = "expandedContainers"
	static let smartFeedsHidingReadArticles = "smartFeedsHidingReadArticles"
	static let feedsHidingReadArticles = "feedsHidingReadArticles"
	static let foldersShowingReadArticles = "foldersShowingReadArticles"
	static let selectedSidebarItem = "selectedSidebarItem"
	static let selectedArticle = "selectedArticle"
	static let didMigrateLegacyStateRestorationInfo = "didMigrateLegacyStateRestorationInfo"
	static let splitViewPreferredDisplayMode = "splitViewPreferredDisplayMode"
	static let timelineWidth = "timelineWidth"
	static let sidebarWidth = "sidebarWidth"
	static let didMigrateAppGroupDefaults = "didMigrateAppGroupDefaults"

	// Rillink iOS V1.0 preferences
	static let articleListStyle = "rillink.ios.articleListStyle"
	static let startPageOption = "rillink.ios.startPageOption"
	static let accentColorOption = "rillink.ios.accentColorOption"
	static let timelineOrderingMode = "rillink.ios.timelineOrderingMode"
	static let timelineGroupingMode = "rillink.ios.timelineGroupingMode"
	static let readerHorizontalMargin = "rillink.ios.readerHorizontalMargin"
	static let readerLineHeightValue = "rillink.ios.readerLineHeightValue"
	static let markAsReadOnOpening = "rillink.ios.markAsReadOnOpening"
	static let customFolderOrder = "rillink.ios.customFolderOrder"
	static let hasShownGestureOnboarding = "rillink.ios.hasShownGestureOnboarding"
	static let articleReadingProgressMap = "rillink.ios.articleReadingProgressMap"
	static let lastOpenedCollectionKey = "rillink.ios.lastOpenedCollectionKey"

	// Keys that used to be stored in the app-group suite.
	static let appGroupKeys = [userInterfaceColorPalette, firstRunDate, timelineGroupByFeed, refreshClearsReadArticles, timelineNumberOfLines, timelineIconDimension, timelineSortDirection, articleFullscreenAvailable, articleFullscreenEnabled, confirmMarkAllAsRead, articleContentJavascriptEnabled, splitViewPreferredDisplayMode, lastRefresh]
}

extension AppDefaults {

	fileprivate static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "AppDefaults")

	static var useSystemBrowser: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.useSystemBrowser)
		}
		set {
			UserDefaults.standard.setValue(newValue, forKey: Key.useSystemBrowser)
			NotificationCenter.default.post(name: .useSystemBrowserDidChange, object: nil)
		}
	}

	static var timelineGroupByFeed: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.timelineGroupByFeed)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.timelineGroupByFeed)
		}
	}

	static var refreshClearsReadArticles: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.refreshClearsReadArticles)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.refreshClearsReadArticles)
		}
	}

	static var timelineSortDirection: ComparisonResult {
		get {
			AppDefaults.sortDirection(for: Key.timelineSortDirection)
		}
		set {
			AppDefaults.setSortDirection(for: Key.timelineSortDirection, newValue)
		}
	}

	static var articleFullscreenAvailable: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.articleFullscreenAvailable)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.articleFullscreenAvailable)
			NotificationCenter.default.post(name: .articleFullscreenAvailableDidChange, object: nil)
		}
	}

	static var articleFullscreenEnabled: Bool {
		get {
			articleFullscreenAvailable && UserDefaults.standard.bool(forKey: Key.articleFullscreenEnabled)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.articleFullscreenEnabled)
		}
	}

	static var logicalArticleFullscreenEnabled: Bool {
		articleFullscreenAvailable && articleFullscreenEnabled
	}

	static var confirmMarkAllAsRead: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.confirmMarkAllAsRead)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.confirmMarkAllAsRead)
		}
	}

	static var showPreviewInTimelineContextMenu: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.showPreviewInTimelineContextMenu)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.showPreviewInTimelineContextMenu)
		}
	}

	static var articleSwipeNavigationEnabled: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.articleSwipeNavigationEnabled)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.articleSwipeNavigationEnabled)
			NotificationCenter.default.post(name: .articleSwipeNavigationEnabledDidChange, object: nil)
		}
	}

	static var splitViewPreferredDisplayMode: Int {
		get {
			UserDefaults.standard.integer(forKey: Key.splitViewPreferredDisplayMode)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.splitViewPreferredDisplayMode)
		}
	}

	// The iPad timeline column width. nil until the user has resized it.
	static var timelineWidth: Int? {
		get {
			UserDefaults.standard.object(forKey: Key.timelineWidth) as? Int
		}
		set {
			if let newValue {
				UserDefaults.standard.set(newValue, forKey: Key.timelineWidth)
			} else {
				UserDefaults.standard.removeObject(forKey: Key.timelineWidth)
			}
		}
	}

	// The iPad sidebar column width. nil until the user has resized it.
	static var sidebarWidth: Int? {
		get {
			UserDefaults.standard.object(forKey: Key.sidebarWidth) as? Int
		}
		set {
			if let newValue {
				UserDefaults.standard.set(newValue, forKey: Key.sidebarWidth)
			} else {
				UserDefaults.standard.removeObject(forKey: Key.sidebarWidth)
			}
		}
	}

	static var lastRefresh: Date? {
		get {
			AppDefaults.date(for: Key.lastRefresh)
		}
		set {
			AppDefaults.setDate(for: Key.lastRefresh, newValue)
		}
	}

	static var hideReadFeeds: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.hideReadFeeds)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.hideReadFeeds)
			NotificationCenter.default.post(name: .hideReadItemsDidChange, object: nil)
		}
	}

	static var isShowingExtractedArticle: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.isShowingExtractedArticle)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.isShowingExtractedArticle)
		}
	}

	static var articleWindowScrollY: Int {
		get {
			UserDefaults.standard.integer(forKey: Key.articleWindowScrollY)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.articleWindowScrollY)
		}
	}

	static var expandedContainers: Set<ContainerIdentifier> {
		get {
			guard let rawIdentifiers = UserDefaults.standard.array(forKey: Key.expandedContainers) as? [[String: String]] else {
				return Set<ContainerIdentifier>()
			}
			let containerIdentifiers = rawIdentifiers.compactMap { ContainerIdentifier(userInfo: $0) }
			return Set(containerIdentifiers)
		}
		set {
			Self.logger.debug("AppDefaults: set expandedContainers: \(newValue)")
			let containerIdentifierUserInfos = newValue.compactMap { $0.userInfo }
			UserDefaults.standard.set(containerIdentifierUserInfos, forKey: Key.expandedContainers)
		}
	}

	static var smartFeedsHidingReadArticles: Set<String> {
		get {
			let smartFeedIDs = UserDefaults.standard.array(forKey: Key.smartFeedsHidingReadArticles) as? [String] ?? []
			return Set(smartFeedIDs)
		}
		set {
			let array = Array(newValue)
			UserDefaults.standard.set(array, forKey: Key.smartFeedsHidingReadArticles)
		}
	}

	static var feedsHidingReadArticles: [String: Set<String>] { // Account id: Set<feed.feedID>
		get {
			guard let d = UserDefaults.standard.dictionary(forKey: Key.feedsHidingReadArticles) as? [String: [String]] else {
				return [String: Set<String>]()
			}
			return d.mapValues { Set($0) }
		}
		set {
			let d = newValue.mapValues { Array($0) }
			UserDefaults.standard.set(d, forKey: Key.feedsHidingReadArticles)
		}
	}

	static var foldersShowingReadArticles: [String: Set<String>] { // Account id: Set<folder.nameForDisplay>
		get {
			guard let d = UserDefaults.standard.dictionary(forKey: Key.foldersShowingReadArticles) as? [String: [String]] else {
				return [String: Set<String>]()
			}
			return d.mapValues { Set($0) }
		}
		set {
			let d = newValue.mapValues { Array($0) }
			UserDefaults.standard.set(d, forKey: Key.foldersShowingReadArticles)
		}
	}

	static var selectedSidebarItem: SidebarItemIdentifier? {
		get {
			guard let userInfo = UserDefaults.standard.dictionary(forKey: Key.selectedSidebarItem) as? [String: String] else {
				return nil
			}
			return SidebarItemIdentifier(userInfo: userInfo)
		}
		set {
			guard let newValue else {
				UserDefaults.standard.removeObject(forKey: Key.selectedSidebarItem)
				return
			}
			UserDefaults.standard.set(newValue.userInfo, forKey: Key.selectedSidebarItem)
		}
	}

	static var selectedArticle: ArticleSpecifier? {
		get {
			guard let d = UserDefaults.standard.dictionary(forKey: Key.selectedArticle) as? [String: String] else {
				return nil
			}
			return ArticleSpecifier(dictionary: d)
		}
		set {
			guard let newValue else {
				UserDefaults.standard.removeObject(forKey: Key.selectedArticle)
				return
			}
			UserDefaults.standard.set(newValue.dictionary, forKey: Key.selectedArticle)
		}
	}

	static var didMigrateLegacyStateRestorationInfo: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.didMigrateLegacyStateRestorationInfo)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.didMigrateLegacyStateRestorationInfo)
		}
	}

	// MARK: - Rillink iOS V1.0 Preferences

	static var articleListStyle: ArticleListStyle {
		get {
			ArticleListStyle(rawValue: UserDefaults.standard.integer(forKey: Key.articleListStyle)) ?? .standard
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: Key.articleListStyle)
			NotificationCenter.default.post(name: .articleListStyleDidChange, object: nil)
		}
	}

	static var startPageOption: StartPageOption {
		get {
			StartPageOption(rawValue: UserDefaults.standard.integer(forKey: Key.startPageOption)) ?? .lastOpened
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: Key.startPageOption)
		}
	}

	static var accentColorOption: AccentColorOption {
		get {
			AccentColorOption(rawValue: UserDefaults.standard.integer(forKey: Key.accentColorOption)) ?? .blue
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: Key.accentColorOption)
			NotificationCenter.default.post(name: .accentColorDidChange, object: nil)
		}
	}

	static var timelineOrderingMode: TimelineOrderingMode {
		get {
			TimelineOrderingMode(rawValue: UserDefaults.standard.integer(forKey: Key.timelineOrderingMode)) ?? .newestFirst
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: Key.timelineOrderingMode)
			switch newValue {
			case .newestFirst, .recentlyArchived:
				timelineSortDirection = .orderedDescending
			case .oldestFirst:
				timelineSortDirection = .orderedAscending
			}
			NotificationCenter.default.post(name: .timelineGroupingDidChange, object: nil)
		}
	}

	static var timelineGroupingMode: TimelineGroupingMode {
		get {
			TimelineGroupingMode(rawValue: UserDefaults.standard.integer(forKey: Key.timelineGroupingMode)) ?? .byDate
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: Key.timelineGroupingMode)
			timelineGroupByFeed = (newValue == .bySource)
			NotificationCenter.default.post(name: .timelineGroupingDidChange, object: nil)
		}
	}

	static var readerHorizontalMargin: Int {
		get {
			let value = UserDefaults.standard.integer(forKey: Key.readerHorizontalMargin)
			return (16...36).contains(value) ? value : 22
		}
		set {
			let clamped = min(max(newValue, 16), 36)
			UserDefaults.standard.set(clamped, forKey: Key.readerHorizontalMargin)
			NotificationCenter.default.post(name: .readerTypographyDidChange, object: nil)
		}
	}

	static var readerLineHeightValue: Double {
		get {
			let value = UserDefaults.standard.double(forKey: Key.readerLineHeightValue)
			return (1.35...2.10).contains(value) ? value : 1.65
		}
		set {
			let clamped = min(max(newValue, 1.35), 2.10)
			UserDefaults.standard.set(clamped, forKey: Key.readerLineHeightValue)
			NotificationCenter.default.post(name: .readerTypographyDidChange, object: nil)
		}
	}

	static var markAsReadOnOpening: Bool {
		get {
			if UserDefaults.standard.object(forKey: Key.markAsReadOnOpening) == nil {
				return true
			}
			return UserDefaults.standard.bool(forKey: Key.markAsReadOnOpening)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.markAsReadOnOpening)
		}
	}

	static var customFolderOrder: [String] {
		get {
			UserDefaults.standard.stringArray(forKey: Key.customFolderOrder) ?? []
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.customFolderOrder)
			NotificationCenter.default.post(name: .folderOrderDidChange, object: nil)
		}
	}

	static var hasShownGestureOnboarding: Bool {
		get {
			UserDefaults.standard.bool(forKey: Key.hasShownGestureOnboarding)
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Key.hasShownGestureOnboarding)
		}
	}

	static var lastOpenedCollectionKey: String? {
		get {
			UserDefaults.standard.string(forKey: Key.lastOpenedCollectionKey)
		}
		set {
			if let newValue {
				UserDefaults.standard.set(newValue, forKey: Key.lastOpenedCollectionKey)
			} else {
				UserDefaults.standard.removeObject(forKey: Key.lastOpenedCollectionKey)
			}
		}
	}

	static func savedReadingScrollY(for articleKey: String) -> Int {
		guard let map = UserDefaults.standard.dictionary(forKey: Key.articleReadingProgressMap) as? [String: Int] else {
			return 0
		}
		return map[articleKey] ?? 0
	}

	static func saveReadingScrollY(_ y: Int, for articleKey: String) {
		var map = (UserDefaults.standard.dictionary(forKey: Key.articleReadingProgressMap) as? [String: Int]) ?? [:]
		if y <= 10 {
			map.removeValue(forKey: articleKey)
		} else {
			map[articleKey] = y
			if map.count > 250 {
				let keysToRemove = Array(map.keys.prefix(map.count - 200))
				for key in keysToRemove {
					map.removeValue(forKey: key)
				}
			}
		}
		UserDefaults.standard.set(map, forKey: Key.articleReadingProgressMap)
	}

	static func resetReaderDisplayDefaults() {
		readerFontFamily = .sans
		readerFontSize = 17
		readerLineHeightValue = 1.65
		readerHorizontalMargin = 22
		userInterfaceColorPalette = .automatic
	}

	@MainActor static func registerDefaults() {
		// Must run before register(defaults:) so registered values aren’t copied as explicit ones.
		migrateAppGroupDefaultsIfNeeded()
		migrateFadeReadArticlesDefaultIfNeeded()

		let platformDefaults: [String: Any] = [
			Key.refreshInterval: RefreshInterval.every15Minutes.rawValue,
			Key.refreshClearsReadArticles: false,
			Key.timelineNumberOfLines: 2,
			Key.timelineIconDimension: IconSize.medium.rawValue,
			Key.articleFullscreenAvailable: false,
			Key.articleFullscreenEnabled: false,
			Key.confirmMarkAllAsRead: false,
			Key.showPreviewInTimelineContextMenu: false,
			Key.articleSwipeNavigationEnabled: true,
			Key.splitViewPreferredDisplayMode: UISplitViewController.DisplayMode.oneBesideSecondary.rawValue
		]

		let defaults = commonRegisteredDefaults.merging(platformDefaults) { _, platformValue in platformValue }
		UserDefaults.standard.register(defaults: defaults)
	}

	/// Copies each key’s value from source to destination, unless destination already has a value.
	static func migrate(from source: UserDefaults, to destination: UserDefaults, keys: [String]) {
		for key in keys {
			if let value = source.object(forKey: key), destination.object(forKey: key) == nil {
				destination.set(value, forKey: key)
			}
		}
	}
}

private extension AppDefaults {

	/// Moves settings from the app-group suite to UserDefaults.standard, then deletes the suite.
	/// <https://github.com/Ranchero-Software/NetNewsWire/issues/5466>
	static func migrateAppGroupDefaultsIfNeeded() {
		guard !UserDefaults.standard.bool(forKey: Key.didMigrateAppGroupDefaults) else {
			return
		}
		UserDefaults.standard.set(true, forKey: Key.didMigrateAppGroupDefaults)

		guard let appIdentifierPrefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String, let bundleIdentifier = Bundle.main.bundleIdentifier else {
			return
		}
		let suiteName = "\(appIdentifierPrefix)group.\(bundleIdentifier)"
		guard let appGroupDefaults = UserDefaults(suiteName: suiteName) else {
			return
		}
		migrate(from: appGroupDefaults, to: UserDefaults.standard, keys: Key.appGroupKeys)
		appGroupDefaults.removePersistentDomain(forName: suiteName)
	}

	static func setSortDirection(for key: String, _ value: ComparisonResult) {
		if value == .orderedAscending {
			UserDefaults.standard.set(ComparisonResult.orderedAscending.rawValue, forKey: key)
		} else {
			UserDefaults.standard.set(ComparisonResult.orderedDescending.rawValue, forKey: key)
		}
	}
}

struct StateRestorationInfo {
	let hideReadFeeds: Bool
	let expandedContainers: Set<ContainerIdentifier>
	let selectedSidebarItem: SidebarItemIdentifier?
	let smartFeedsHidingReadArticles: Set<String>
	let feedsHidingReadArticles: [String: Set<String>]
	let foldersShowingReadArticles: [String: Set<String>]
	let selectedArticle: ArticleSpecifier?
	let articleWindowScrollY: Int
	let isShowingExtractedArticle: Bool

	init(hideReadFeeds: Bool,
	     expandedContainers: Set<ContainerIdentifier>,
	     selectedSidebarItem: SidebarItemIdentifier?,
	     smartFeedsHidingReadArticles: Set<String>,
	     feedsHidingReadArticles: [String: Set<String>],
	     foldersShowingReadArticles: [String: Set<String>],
	     selectedArticle: ArticleSpecifier?,
	     articleWindowScrollY: Int,
	     isShowingExtractedArticle: Bool) {
		self.hideReadFeeds = hideReadFeeds
		self.expandedContainers = expandedContainers
		self.selectedSidebarItem = selectedSidebarItem
		self.smartFeedsHidingReadArticles = smartFeedsHidingReadArticles
		self.feedsHidingReadArticles = feedsHidingReadArticles
		self.foldersShowingReadArticles = foldersShowingReadArticles
		self.selectedArticle = selectedArticle
		self.articleWindowScrollY = articleWindowScrollY
		self.isShowingExtractedArticle = isShowingExtractedArticle

		AppDefaults.logger.debug("AppDefaults: StateRestorationInfo:\nexpandedContainers: \(expandedContainers)\nselectedSidebarItem: \(selectedSidebarItem?.userInfo ?? [String: String]())\nsmartFeedsHidingReadArticles: \(smartFeedsHidingReadArticles)\nfeedsHidingReadArticles: \(feedsHidingReadArticles)\nfoldersShowingReadArticles: \(foldersShowingReadArticles)\nselectedArticle: \(selectedArticle?.dictionary ?? [String: String]())\narticleWindowScrollY: \(articleWindowScrollY)\nisShowingExtractedArticle: \(isShowingExtractedArticle ? "true" : "false")")
	}

	init() {
		self.init(hideReadFeeds: AppDefaults.hideReadFeeds,
				  expandedContainers: AppDefaults.expandedContainers,
				  selectedSidebarItem: AppDefaults.selectedSidebarItem,
				  smartFeedsHidingReadArticles: AppDefaults.smartFeedsHidingReadArticles,
				  feedsHidingReadArticles: AppDefaults.feedsHidingReadArticles,
				  foldersShowingReadArticles: AppDefaults.foldersShowingReadArticles,
				  selectedArticle: AppDefaults.selectedArticle,
				  articleWindowScrollY: AppDefaults.articleWindowScrollY,
				  isShowingExtractedArticle: AppDefaults.isShowingExtractedArticle)
	}

	// TODO: Delete for NetNewsWire 7.1.
	init(legacyState: NSUserActivity?) {
		if AppDefaults.didMigrateLegacyStateRestorationInfo {
			self.init()
			return
		}

		AppDefaults.didMigrateLegacyStateRestorationInfo = true

		// Extract legacy window state if available
		guard let windowState = legacyState?.userInfo?[UserInfoKey.windowState] as? [AnyHashable: Any] else {
			self.init()
			return
		}

		let hideReadFeeds: Bool
		if let legacyValue = windowState[UserInfoKey.readFeedsFilterState] as? Bool {
			hideReadFeeds = legacyValue
		} else {
			hideReadFeeds = AppDefaults.hideReadFeeds
		}

		let expandedContainers: Set<ContainerIdentifier>
		if let legacyState = windowState[UserInfoKey.containerExpandedWindowState] as? [[AnyHashable: AnyHashable]] {
			let convertedState = legacyState.compactMap { dict -> [String: String]? in
				var stringDict = [String: String]()
				for (key, value) in dict {
					if let keyString = key as? String, let valueString = value as? String {
						stringDict[keyString] = valueString
					}
				}
				return stringDict.isEmpty ? nil : stringDict
			}
			let containerIdentifiers = convertedState.compactMap { ContainerIdentifier(userInfo: $0) }
			expandedContainers = Set(containerIdentifiers)
		} else {
			expandedContainers = AppDefaults.expandedContainers
		}

		let sidebarItemsHidingReadArticles: Set<SidebarItemIdentifier>
		if let legacyState = windowState[UserInfoKey.readArticlesFilterState] as? [[AnyHashable: AnyHashable]: Bool] {
			let enabledFeeds = legacyState.filter { $0.value == true }
			let convertedState = enabledFeeds.keys.compactMap { key -> [String: String]? in
				var stringDict = [String: String]()
				for (k, v) in key {
					if let keyString = k as? String, let valueString = v as? String {
						stringDict[keyString] = valueString
					}
				}
				return stringDict.isEmpty ? nil : stringDict
			}
			let sidebarItemIdentifiers = convertedState.compactMap { SidebarItemIdentifier(userInfo: $0) }
			sidebarItemsHidingReadArticles = Set(sidebarItemIdentifiers)
		} else {
			sidebarItemsHidingReadArticles = Set<SidebarItemIdentifier>()
		}

		var smartFeedsHidingReadArticles = Set<String>()
		var feedsHidingReadArticles = [String: Set<String>]()
		for sidebarItem in sidebarItemsHidingReadArticles {
			switch sidebarItem {
			case .smartFeed(let id):
				smartFeedsHidingReadArticles.insert(id)
			case .feed(let accountID, let feedID):
				var feedIDs = feedsHidingReadArticles[accountID] ?? Set<String>()
				feedIDs.insert(feedID)
				feedsHidingReadArticles[accountID] = feedIDs
			default:
				continue
			}
		}

		let selectedSidebarItem: SidebarItemIdentifier?
		if let legacyState = windowState[UserInfoKey.feedIdentifier] as? [String: String],
		   let sidebarItemIdentifier = SidebarItemIdentifier(userInfo: legacyState) {
			selectedSidebarItem = sidebarItemIdentifier
		} else {
			selectedSidebarItem = AppDefaults.selectedSidebarItem
		}

		self.init(hideReadFeeds: hideReadFeeds,
				  expandedContainers: expandedContainers,
				  selectedSidebarItem: selectedSidebarItem,
				  smartFeedsHidingReadArticles: smartFeedsHidingReadArticles,
				  feedsHidingReadArticles: feedsHidingReadArticles,
				  foldersShowingReadArticles: AppDefaults.foldersShowingReadArticles,
				  selectedArticle: AppDefaults.selectedArticle,
				  articleWindowScrollY: AppDefaults.articleWindowScrollY,
				  isShowingExtractedArticle: AppDefaults.isShowingExtractedArticle)
	}
}
