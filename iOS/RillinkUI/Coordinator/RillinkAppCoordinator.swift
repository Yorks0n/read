//
//  RillinkAppCoordinator.swift
//  Rillink-iOS
//
//  Central navigation coordinator, Contextual Action Overlay (CAO) menu provider,
//  and action dispatcher for the redesigned Rillink iOS experience.
//

import UIKit
import SwiftUI
import SafariServices
import UserNotifications
import Account
import Articles
import RSCore

@MainActor final class RillinkAppCoordinator: NSObject {

	let rootViewController: RillinkGestureContainerViewController
	private let homeViewController: RillinkHomeViewController
	private weak var activeLongPressGesture: UILongPressGestureRecognizer?

	override init() {
		let home = RillinkHomeViewController()
		self.homeViewController = home
		self.rootViewController = RillinkGestureContainerViewController(rootViewController: home)
		super.init()
		home.coordinator = self
	}

	private var navController: UINavigationController {
		rootViewController.navigationHost
	}

	private var activeTimelineController: RillinkTimelineViewController? {
		navController.topViewController as? RillinkTimelineViewController
	}

	private var activeReaderController: RillinkReaderViewController? {
		navController.topViewController as? RillinkReaderViewController
	}

	// MARK: - Startup & State Restoration (Spec Section 16)

	func restoreInitialRouteIfNeeded(skipRestore: Bool) {
		guard !skipRestore else {
			return
		}
		switch AppDefaults.startPageOption {
		case .home:
			break
		case .unread:
			openCollection(.system(.unread), animated: false)
		case .inbox:
			openCollection(.system(.inbox), animated: false)
		case .lastOpened:
			if let key = AppDefaults.lastOpenedCollectionKey,
			   let collection = resolveCollection(from: key) {
				openCollection(collection, animated: false)
			}
		}
	}

	private func resolveCollection(from persistenceKey: String) -> RillinkCollection? {
		let parts = persistenceKey.split(separator: ":", maxSplits: 2).map(String.init)
		guard let kind = parts.first else {
			return nil
		}
		switch kind {
		case "system":
			guard parts.count >= 2, let sys = SystemCollectionKind(rawValue: parts[1]) else {
				return nil
			}
			if sys == .newsletter && !SmartFeedsController.shared.shouldShowNewsletterFeed {
				return nil
			}
			if sys == .allArticles && !AppDefaults.showAllArticlesFeed {
				return nil
			}
			return .system(sys)
		case "folder":
			guard parts.count >= 3,
				  let folderID = Int(parts[2]),
				  let account = AccountManager.shared.existingAccount(accountID: parts[1]),
				  let folder = account.existingFolder(withID: folderID) else {
				return nil
			}
			return .folder(folder)
		case "unfiled":
			guard parts.count >= 2,
				  let account = AccountManager.shared.existingAccount(accountID: parts[1]) else {
				return nil
			}
			return .unfiledFeeds(account)
		case "feed":
			guard parts.count >= 3,
				  let account = AccountManager.shared.existingAccount(accountID: parts[1]),
				  let feed = account.existingFeed(withFeedID: parts[2]) else {
				return nil
			}
			return .feed(feed)
		default:
			return nil
		}
	}

	// MARK: - Navigation (Home -> Timeline -> Reader / View Feeds)

	func openCollection(_ collection: RillinkCollection, animated: Bool = true) {
		AppDefaults.lastOpenedCollectionKey = collection.persistenceKey
		let timelineVC = RillinkTimelineViewController(collection: collection)
		timelineVC.coordinator = self
		navController.pushViewController(timelineVC, animated: animated)
	}

	func openViewFeeds(for folder: Folder, animated: Bool = true) {
		let viewFeedsVC = RillinkViewFeedsViewController(folder: folder)
		viewFeedsVC.coordinator = self
		navController.pushViewController(viewFeedsVC, animated: animated)
	}

	func openReader(session: ReadingSession, animated: Bool = true) {
		let readerVC = RillinkReaderViewController(session: session)
		readerVC.coordinator = self
		navController.pushViewController(readerVC, animated: animated)
	}

	func popToHome(animated: Bool = true) {
		AppDefaults.lastOpenedCollectionKey = nil
		navController.popToRootViewController(animated: animated)
	}

	// MARK: - Contextual Action Overlay Presentation

	func presentContextMenu(for context: MenuContext, longPressScrubAnchor: CGPoint? = nil) {
		let screen = buildMenuScreen(for: context)
		let onDisplayChange: (() -> Void)? = { [weak self] in
			self?.activeReaderController?.applyLiveTypography(animated: true)
		}
		rootViewController.presentOverlay(
			screen: screen,
			onDisplayChange: onDisplayChange,
			longPressScrubAnchor: longPressScrubAnchor
		)
	}

	/// Unified handler for long-press context menus supporting continuous drag-to-select (scrub)
	/// and release-to-trigger / empty-area-cancel without lifting the finger.
	func handleContextMenuLongPress(
		_ gesture: UILongPressGestureRecognizer,
		contextProvider: () -> MenuContext?
	) {
		switch gesture.state {
		case .began:
			guard let context = contextProvider() else {
				return
			}
			activeLongPressGesture = gesture
			Haptics.impact(.light)
			let anchorInContainer = gesture.location(in: rootViewController.view)
			presentContextMenu(for: context, longPressScrubAnchor: anchorInContainer)

		case .changed:
			guard activeLongPressGesture === gesture else {
				return
			}
			let pointInContainer = gesture.location(in: rootViewController.view)
			rootViewController.updateLongPressScrub(at: pointInContainer)

		case .ended, .cancelled, .failed:
			guard activeLongPressGesture === gesture else {
				return
			}
			activeLongPressGesture = nil
			let pointInContainer = gesture.location(in: rootViewController.view)
			rootViewController.endLongPressScrub(
				at: pointInContainer,
				cancelled: gesture.state != .ended
			)

		default:
			break
		}
	}

	// MARK: - ActionMenuProvider (Spec Sections 10, 11, 12, 13)

	func buildMenuScreen(for context: MenuContext) -> ActionMenuScreen {
		switch context {
		case .home:
			return buildHomeMenu()
		case .timeline(let collection):
			return buildTimelineMenu(for: collection)
		case .viewFeeds(let folder):
			return buildViewFeedsMenu(for: folder)
		case .reader(let article, let isInTrash):
			return buildReaderMenu(for: article, isInTrash: isInTrash)
		case .folder(let folder):
			return buildFolderContextMenu(for: folder)
		case .feed(let feed):
			return buildFeedContextMenu(for: feed)
		case .article(let article, let isInTrash):
			return buildArticleContextMenu(for: article, isInTrash: isInTrash)
		case .systemCollection(let kind):
			return buildSystemCollectionContextMenu(for: kind)
		}
	}

	// MARK: 10. Home Menu

	private func buildHomeMenu() -> ActionMenuScreen {
		let importGroup = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Save a Link", comment: "Menu: Save a Link"),
				systemImage: "link.badge.plus",
				iconTint: DesignTokens.Colors.semanticInbox
			) { [weak self] in
				self?.showSaveLink()
			},
			ActionMenuItem(
				title: NSLocalizedString("Add Subscription", comment: "Menu: Add Subscription"),
				systemImage: "plus.circle",
				iconTint: DesignTokens.Colors.accentAction
			) { [weak self] in
				self?.showAddFeed()
			},
			ActionMenuItem(
				title: NSLocalizedString("New Folder", comment: "Menu: New Folder"),
				systemImage: "folder.badge.plus",
				iconTint: DesignTokens.Colors.textSecondary
			) { [weak self] in
				self?.showAddFolder()
			}
		])

		let dataGroup = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Refresh", comment: "Menu: Refresh"),
				systemImage: "arrow.clockwise"
			) { [weak self] in
				self?.refreshAllSources(completion: nil)
			},
			ActionMenuItem(
				title: NSLocalizedString("Search", comment: "Menu: Search"),
				systemImage: "magnifyingglass"
			) { [weak self] in
				self?.showGlobalSearch()
			},
			ActionMenuItem(
				title: NSLocalizedString("Mark Old Articles Read", comment: "Menu: Mark Old Articles Read"),
				systemImage: "clock.badge.checkmark",
				submenu: .screen { [weak self] in
					self?.buildMarkOldArticlesSubmenu(scopeTitle: NSLocalizedString("All Accounts", comment: "Scope")) { days in
						self?.markOldArticlesReadGlobally(olderThanDays: days)
					} ?? ActionMenuScreen(groups: [])
				}
			)
		])

		let isHidingRead = AppDefaults.hideReadFeeds
		let organizeGroup = ActionMenuGroup(items: [
			ActionMenuItem(
				title: isHidingRead
					? NSLocalizedString("Show Read Items", comment: "Menu: Show Read Items")
					: NSLocalizedString("Hide Read Items", comment: "Menu: Hide Read Items"),
				systemImage: isHidingRead ? "eye" : "eye.slash",
				isSelected: isHidingRead,
				showsCheckmarkWhenSelected: false
			) { [weak self] in
				AppDefaults.hideReadFeeds.toggle()
				self?.homeViewController.reloadData(animated: true)
			},
			ActionMenuItem(
				title: NSLocalizedString("Edit Folders", comment: "Menu: Edit Folders"),
				systemImage: "folder"
			) { [weak self] in
				self?.showEditFolders()
			}
		])

		let settingsGroup = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Settings", comment: "Menu: Settings"),
				systemImage: "gearshape"
			) { [weak self] in
				self?.showSettings()
			}
		])

		return ActionMenuScreen(groups: [importGroup, dataGroup, organizeGroup, settingsGroup])
	}

	// MARK: 11. Timeline Menu (Dynamic by Collection Type)

	private func buildTimelineMenu(for collection: RillinkCollection) -> ActionMenuScreen {
		var groups: [ActionMenuGroup] = []

		// Collection-specific primary actions (Spec Section 11.1)
		switch collection {
		case .system(.inbox):
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Save a Link", comment: "Menu: Save a Link"),
					systemImage: "link.badge.plus",
					iconTint: DesignTokens.Colors.semanticInbox
				) { [weak self] in
					self?.showSaveLink()
				}
			]))

		case .system(.newsletter):
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Manage Newsletter", comment: "Menu: Manage Newsletter"),
					systemImage: "envelope",
					iconTint: DesignTokens.Colors.semanticNewsletter
				) { [weak self] in
					self?.showNewsletterSettings()
				}
			]))

		case .folder(let folder):
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Add Subscription", comment: "Menu: Add Subscription"),
					systemImage: "plus.circle",
					iconTint: DesignTokens.Colors.accentAction
				) { [weak self] in
					AppDefaults.addFeedFolderName = folder.nameForDisplay
					AppDefaults.addFeedAccountID = folder.account?.accountID
					self?.showAddFeed()
				},
				ActionMenuItem(
					title: NSLocalizedString("View Feeds", comment: "Menu: View Feeds"),
					systemImage: "list.bullet"
				) { [weak self] in
					self?.openViewFeeds(for: folder)
				}
			]))

		case .feed(let feed):
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Edit Subscription", comment: "Menu: Edit Subscription"),
					systemImage: "slider.horizontal.3"
				) { [weak self] in
					self?.showFeedInspector(for: feed)
				},
				ActionMenuItem(
					title: NSLocalizedString("Unsubscribe", comment: "Menu: Unsubscribe"),
					systemImage: "minus.circle",
					isDestructive: true
				) { [weak self] in
					self?.confirmUnsubscribe(feed: feed)
				}
			]))

		case .system(.trash):
			let trashItems = activeTimelineController?.currentArticles ?? []
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Restore All", comment: "Menu: Restore All"),
					systemImage: "arrow.uturn.backward",
					iconTint: DesignTokens.Colors.accentAction,
					isEnabled: !trashItems.isEmpty
				) { [weak self] in
					self?.restoreAllTrashedArticles()
				},
				ActionMenuItem(
					title: NSLocalizedString("Empty Trash", comment: "Menu: Empty Trash"),
					systemImage: "trash",
					isDestructive: true,
					isEnabled: !trashItems.isEmpty
				) { [weak self] in
					self?.confirmEmptyTrash()
				}
			]))

		case .system(.unread), .system(.allArticles), .system(.archive), .unfiledFeeds:
			break
		}

		// Source Filter for Unread / All Articles / Archive
		if collection.supportsSourceFilter, let timeline = activeTimelineController {
			let currentFilter = timeline.sourceFilter
			let filterTitle = currentFilter == .all
				? NSLocalizedString("Filter by Source", comment: "Menu: Filter by Source")
				: String(format: NSLocalizedString("Source: %@", comment: "Active source filter"), currentFilter.title)
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: filterTitle,
					systemImage: "line.3.horizontal.decrease",
					isSelected: currentFilter != .all,
					submenu: .screen { [weak self] in
						self?.buildSourceFilterSubmenu(for: timeline) ?? ActionMenuScreen(groups: [])
					}
				)
			]))
		}

		// Data & Ordering group
		var dataItems: [ActionMenuItem] = []
		if !collection.isTrash && !collection.isArchiveCollection {
			dataItems.append(ActionMenuItem(
				title: NSLocalizedString("Refresh", comment: "Menu: Refresh"),
				systemImage: "arrow.clockwise"
			) { [weak self] in
				self?.activeTimelineController?.triggerRefresh()
			})
		}

		dataItems.append(ActionMenuItem(
			title: NSLocalizedString("Search Articles", comment: "Menu: Search Articles"),
			systemImage: "magnifyingglass"
		) { [weak self] in
			self?.showScopedSearch()
		})

		if !collection.isTrash {
			dataItems.append(ActionMenuItem(
				title: NSLocalizedString("Ordering & Grouping", comment: "Menu: Ordering & Grouping"),
				systemImage: "arrow.up.arrow.down",
				submenu: .screen { [weak self] in
					self?.buildOrderingGroupingSubmenu(isArchive: collection.isArchiveCollection) ?? ActionMenuScreen(groups: [])
				}
			))
		}

		if !collection.isTrash && !collection.isArchiveCollection {
			dataItems.append(ActionMenuItem(
				title: NSLocalizedString("Mark Old Articles Read", comment: "Menu: Mark Old Articles Read"),
				systemImage: "clock.badge.checkmark",
				submenu: .screen { [weak self] in
					self?.buildMarkOldArticlesSubmenu(scopeTitle: collection.displayTitle) { days in
						self?.activeTimelineController?.markDisplayedArticlesOlderThan(days: days)
					} ?? ActionMenuScreen(groups: [])
				}
			))
		}
		groups.append(ActionMenuGroup(items: dataItems))

		// Reading status group (Trash removes read actions; Unread hides Hide Read Items)
		if !collection.isTrash {
			var readItems: [ActionMenuItem] = []
			if !collection.isUnreadCollection, let timeline = activeTimelineController {
				let hiding = timeline.isHidingReadItems
				readItems.append(ActionMenuItem(
					title: hiding
						? NSLocalizedString("Show Read Items", comment: "Menu: Show Read Items")
						: NSLocalizedString("Hide Read Items", comment: "Menu: Hide Read Items"),
					systemImage: hiding ? "eye" : "eye.slash",
					isSelected: hiding,
					showsCheckmarkWhenSelected: false
				) { [weak timeline] in
					timeline?.isHidingReadItems.toggle()
				})
			}
			if !collection.isArchiveCollection {
				let hasUnread = (activeTimelineController?.currentArticles.contains { !$0.status.read }) ?? false
				readItems.append(ActionMenuItem(
					title: NSLocalizedString("Mark All as Read", comment: "Menu: Mark All as Read"),
					systemImage: "checkmark.circle",
					isEnabled: hasUnread
				) { [weak self] in
					self?.activeTimelineController?.markAllDisplayedAsRead()
				})
			}
			if !readItems.isEmpty {
				groups.append(ActionMenuGroup(items: readItems))
			}
		}

		// Multi-select + Settings
		let utilityGroup = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Select Articles", comment: "Menu: Select Articles"),
				systemImage: "checklist",
				isEnabled: !(activeTimelineController?.currentArticles.isEmpty ?? true)
			) { [weak self] in
				self?.activeTimelineController?.isMultiSelecting = true
			},
			ActionMenuItem(
				title: NSLocalizedString("Settings", comment: "Menu: Settings"),
				systemImage: "gearshape"
			) { [weak self] in
				self?.showSettings()
			}
		])
		groups.append(utilityGroup)

		return ActionMenuScreen(groups: groups)
	}

	private func buildViewFeedsMenu(for folder: Folder) -> ActionMenuScreen {
		let primary = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Add Subscription", comment: "Menu: Add Subscription"),
				systemImage: "plus.circle",
				iconTint: DesignTokens.Colors.accentAction
			) { [weak self] in
				AppDefaults.addFeedFolderName = folder.nameForDisplay
				AppDefaults.addFeedAccountID = folder.account?.accountID
				self?.showAddFeed()
			},
			ActionMenuItem(
				title: NSLocalizedString("Refresh", comment: "Menu: Refresh"),
				systemImage: "arrow.clockwise"
			) { [weak self] in
				self?.refreshAllSources(completion: nil)
			},
			ActionMenuItem(
				title: NSLocalizedString("Mark All as Read", comment: "Menu: Mark All as Read"),
				systemImage: "checkmark.circle",
				isEnabled: folder.unreadCount > 0
			) { [weak self] in
				self?.markFolderAsRead(folder)
			}
		])
		let manage = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Rename Folder", comment: "Menu: Rename Folder"),
				systemImage: "pencil"
			) { [weak self] in
				self?.promptRenameFolder(folder)
			},
			ActionMenuItem(
				title: NSLocalizedString("Settings", comment: "Menu: Settings"),
				systemImage: "gearshape"
			) { [weak self] in
				self?.showSettings()
			}
		])
		return ActionMenuScreen(groups: [primary, manage])
	}

	// MARK: 12. Reader Menu

	private func buildReaderMenu(for article: Article, isInTrash: Bool) -> ActionMenuScreen {
		var groups: [ActionMenuGroup] = []

		// 1. Article Status
		if !isInTrash {
			let isRead = article.status.read
			let isArchived = article.status.starred
			var statusItems: [ActionMenuItem] = [
				ActionMenuItem(
					title: isRead
						? NSLocalizedString("Mark Unread", comment: "Menu: Mark Unread")
						: NSLocalizedString("Mark Read", comment: "Menu: Mark Read"),
					systemImage: isRead ? "smallcircle.filled.circle" : "circle",
					iconTint: DesignTokens.Colors.semanticUnread
				) {
					markArticles(Set([article]), statusKey: .read, flag: !isRead)
				}
			]
			if article.canAddToInbox {
				statusItems.append(ActionMenuItem(
					title: NSLocalizedString("Add to Inbox", comment: "Menu: Add to Inbox"),
					systemImage: "tray.and.arrow.down",
					iconTint: DesignTokens.Colors.semanticInbox
				) { [weak self] in
					self?.addArticleToInbox(article)
				})
			}
			statusItems.append(ActionMenuItem(
				title: isArchived
					? NSLocalizedString("Remove from Archive", comment: "Menu: Remove from Archive")
					: NSLocalizedString("Archive", comment: "Menu: Archive"),
				systemImage: isArchived ? "archivebox.fill" : "archivebox",
				iconTint: DesignTokens.Colors.semanticArchive
			) {
				markArticles(Set([article]), statusKey: .starred, flag: !isArchived)
			})
			groups.append(ActionMenuGroup(items: statusItems))
		}

		// 2. Share & Visit
		let hasURL = article.preferredURL != nil
		groups.append(ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Share Article", comment: "Menu: Share Article"),
				systemImage: "square.and.arrow.up",
				isEnabled: hasURL
			) { [weak self] in
				self?.shareArticle(article)
			},
			ActionMenuItem(
				title: NSLocalizedString("Copy Link", comment: "Menu: Copy Link"),
				systemImage: "doc.on.doc",
				isEnabled: hasURL
			) {
				if let urlString = article.preferredURL?.absoluteString {
					UIPasteboard.general.string = urlString
					Haptics.notify(.success)
				}
			},
			ActionMenuItem(
				title: NSLocalizedString("Open in Browser", comment: "Menu: Open in Browser"),
				systemImage: "safari",
				isEnabled: hasURL
			) { [weak self] in
				if let url = article.preferredURL {
					self?.openURLInBrowser(url)
				}
			}
		]))

		// 3. Reading Environment
		let activeTranslationMode = activeReaderController?.translationController.currentMode ?? .original
		let translateTitle: String
		if activeTranslationMode == .original {
			translateTitle = NSLocalizedString("Translate", comment: "Menu: Translate")
		} else {
			translateTitle = String(
				format: NSLocalizedString("Translate · %@", comment: "Menu: Active translation mode"),
				activeTranslationMode.displayName
			)
		}
		groups.append(ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Display", comment: "Menu: Reader Display"),
				systemImage: "textformat.size",
				submenu: .displaySettings
			),
			ActionMenuItem(
				title: translateTitle,
				systemImage: "translate",
				isSelected: activeTranslationMode != .original,
				showsCheckmarkWhenSelected: false,
				longPressSubmenu: .screen { [weak self] in
					self?.buildTranslationSubmenu() ?? ActionMenuScreen(groups: [])
				}
			) { [weak self] in
				self?.handleReaderTranslateTap()
			},
			ActionMenuItem(
				title: NSLocalizedString("Reload Article", comment: "Menu: Reload Article"),
				systemImage: "arrow.clockwise"
			) { [weak self] in
				self?.activeReaderController?.reloadOrExtractArticle()
			},
			ActionMenuItem(
				title: NSLocalizedString("Find in Article", comment: "Menu: Find in Article"),
				systemImage: "doc.text.magnifyingglass"
			) { [weak self] in
				self?.activeReaderController?.presentFindInArticle()
			}
		]))

		// 4. Optional Previous / Next in ReadingSession (Spec Section 12)
		if let reader = activeReaderController {
			var navItems: [ActionMenuItem] = []
			if reader.session.hasPrevious {
				navItems.append(ActionMenuItem(
					title: NSLocalizedString("Previous Article", comment: "Menu: Previous Article"),
					systemImage: "chevron.up"
				) { [weak reader] in
					reader?.navigateToPreviousArticle()
				})
			}
			if reader.session.hasNext {
				navItems.append(ActionMenuItem(
					title: NSLocalizedString("Next Article", comment: "Menu: Next Article"),
					systemImage: "chevron.down"
				) { [weak reader] in
					reader?.navigateToNextArticle()
				})
			}
			if !navItems.isEmpty {
				groups.append(ActionMenuGroup(items: navItems))
			}
		}

		// 5. Delete / Restore
		if isInTrash {
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Restore Article", comment: "Menu: Restore Article"),
					systemImage: "arrow.uturn.backward",
					iconTint: DesignTokens.Colors.accentAction
				) { [weak self] in
					Task { @MainActor in
						try? await TrashRetentionManager.shared.restoreFromTrash([article])
						Haptics.notify(.success)
						self?.activeReaderController?.handleArticleRemovedFromSession()
					}
				},
				ActionMenuItem(
					title: NSLocalizedString("Delete Permanently", comment: "Menu: Delete Permanently"),
					systemImage: "trash",
					isDestructive: true
				) { [weak self] in
					Task { @MainActor in
						try? await TrashRetentionManager.shared.deletePermanently([article])
						Haptics.notify(.success)
						self?.activeReaderController?.handleArticleRemovedFromSession()
					}
				}
			]))
		} else if article.canMoveToTrash {
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Move to Trash", comment: "Menu: Move to Trash"),
					systemImage: "trash",
					isDestructive: true
				) { [weak self] in
					Task { @MainActor in
						try? await TrashRetentionManager.shared.moveToTrash([article])
						Haptics.notify(.success)
						self?.activeReaderController?.handleArticleRemovedFromSession()
					}
				}
			]))
		}

		return ActionMenuScreen(groups: groups)
	}

	// MARK: 13. Long-Press Context Menus

	private func buildFolderContextMenu(for folder: Folder) -> ActionMenuScreen {
		let feedCount = folder.topLevelFeeds.filter { !$0.isSynthetic }.count
		let subtitle = String(
			format: NSLocalizedString("%d feeds · %d unread", comment: "Folder context menu subtitle"),
			feedCount,
			folder.unreadCount
		)
		let header = ActionMenuHeader(title: folder.nameForDisplay, subtitle: subtitle)

		let actions = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Open Articles", comment: "Context: Open Articles"),
				systemImage: "doc.plaintext"
			) { [weak self] in
				self?.openCollection(.folder(folder))
			},
			ActionMenuItem(
				title: NSLocalizedString("View Feeds", comment: "Context: View Feeds"),
				systemImage: "list.bullet"
			) { [weak self] in
				self?.openViewFeeds(for: folder)
			},
			ActionMenuItem(
				title: NSLocalizedString("Mark All as Read", comment: "Context: Mark All as Read"),
				systemImage: "checkmark.circle",
				isEnabled: folder.unreadCount > 0
			) { [weak self] in
				self?.markFolderAsRead(folder)
			}
		])

		let manage = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Rename Folder", comment: "Context: Rename Folder"),
				systemImage: "pencil"
			) { [weak self] in
				self?.promptRenameFolder(folder)
			},
			ActionMenuItem(
				title: NSLocalizedString("Delete Folder", comment: "Context: Delete Folder"),
				systemImage: "trash",
				isDestructive: true
			) { [weak self] in
				self?.confirmDeleteFolder(folder)
			}
		])

		return ActionMenuScreen(header: header, groups: [actions, manage])
	}

	private func buildFeedContextMenu(for feed: Feed) -> ActionMenuScreen {
		let host = URL(string: feed.homePageURL ?? feed.url)?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
		let subtitle = feed.unreadCount > 0
			? "\(host) · \(feed.unreadCount) unread"
			: host
		let header = ActionMenuHeader(title: feed.nameForDisplay, subtitle: subtitle)

		let primary = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Open Articles", comment: "Context: Open Articles"),
				systemImage: "doc.plaintext"
			) { [weak self] in
				self?.openCollection(.feed(feed))
			},
			ActionMenuItem(
				title: NSLocalizedString("Refresh", comment: "Context: Refresh"),
				systemImage: "arrow.clockwise"
			) { [weak self] in
				self?.refreshAllSources(completion: nil)
			},
			ActionMenuItem(
				title: NSLocalizedString("Mark All as Read", comment: "Context: Mark All as Read"),
				systemImage: "checkmark.circle",
				isEnabled: feed.unreadCount > 0
			) {
				Task { @MainActor in
					let articles = await feed.fetchUnreadArticlesAsync()
					markArticles(articles, statusKey: .read, flag: true)
					Haptics.notify(.success)
				}
			}
		])

		let manage = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Edit Subscription", comment: "Context: Edit Subscription"),
				systemImage: "slider.horizontal.3"
			) { [weak self] in
				self?.showFeedInspector(for: feed)
			},
			ActionMenuItem(
				title: NSLocalizedString("Move to Folder", comment: "Context: Move to Folder"),
				systemImage: "folder"
			) { [weak self] in
				self?.promptMoveFeedToFolder(feed)
			},
			ActionMenuItem(
				title: NSLocalizedString("Unsubscribe", comment: "Context: Unsubscribe"),
				systemImage: "minus.circle",
				isDestructive: true
			) { [weak self] in
				self?.confirmUnsubscribe(feed: feed)
			}
		])

		return ActionMenuScreen(header: header, groups: [primary, manage])
	}

	private func buildArticleContextMenu(for article: Article, isInTrash: Bool) -> ActionMenuScreen {
		let title = ArticleStringFormatter.shared.truncatedTitle(article)
		let meta = RillinkArticleMetadataFormatter.metadataLine(for: article, includeSource: true)
		let header = ActionMenuHeader(title: title.isEmpty ? NSLocalizedString("Article", comment: "Article") : title, subtitle: meta)

		if isInTrash {
			let group = ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Open Article", comment: "Context: Open Article"),
					systemImage: "doc.plaintext"
				) { [weak self] in
					let list = self?.activeTimelineController?.currentArticles ?? [article]
					self?.openReader(session: ReadingSession(articles: list, startingAt: article, isTrash: true))
				},
				ActionMenuItem(
					title: NSLocalizedString("Restore", comment: "Context: Restore"),
					systemImage: "arrow.uturn.backward",
					iconTint: DesignTokens.Colors.accentAction
				) { [weak self] in
					Task { @MainActor in
						try? await TrashRetentionManager.shared.restoreFromTrash([article])
						Haptics.notify(.success)
						self?.activeTimelineController?.fetchAndDisplayArticles(animated: true)
					}
				},
				ActionMenuItem(
					title: NSLocalizedString("Delete Permanently", comment: "Context: Delete Permanently"),
					systemImage: "trash",
					isDestructive: true
				) { [weak self] in
					Task { @MainActor in
						try? await TrashRetentionManager.shared.deletePermanently([article])
						Haptics.notify(.success)
						self?.activeTimelineController?.fetchAndDisplayArticles(animated: true)
					}
				}
			])
			return ActionMenuScreen(header: header, groups: [group])
		}

		let isRead = article.status.read
		let isArchived = article.status.starred
		let hasURL = article.preferredURL != nil

		var primaryItems: [ActionMenuItem] = [
			ActionMenuItem(
				title: NSLocalizedString("Open Article", comment: "Context: Open Article"),
				systemImage: "doc.plaintext"
			) { [weak self] in
				let list = self?.activeTimelineController?.currentArticles ?? [article]
				self?.openReader(session: ReadingSession(articles: list, startingAt: article, isTrash: false))
			},
			ActionMenuItem(
				title: isRead
					? NSLocalizedString("Mark Unread", comment: "Context: Mark Unread")
					: NSLocalizedString("Mark Read", comment: "Context: Mark Read"),
				systemImage: isRead ? "smallcircle.filled.circle" : "circle",
				iconTint: DesignTokens.Colors.semanticUnread
			) {
				markArticles(Set([article]), statusKey: .read, flag: !isRead)
			}
		]
		if article.canAddToInbox {
			primaryItems.append(ActionMenuItem(
				title: NSLocalizedString("Add to Inbox", comment: "Context: Add to Inbox"),
				systemImage: "tray.and.arrow.down",
				iconTint: DesignTokens.Colors.semanticInbox
			) { [weak self] in
				self?.addArticleToInbox(article)
			})
		}
		primaryItems.append(ActionMenuItem(
			title: isArchived
				? NSLocalizedString("Remove from Archive", comment: "Context: Remove from Archive")
				: NSLocalizedString("Archive", comment: "Context: Archive"),
			systemImage: isArchived ? "archivebox.fill" : "archivebox",
			iconTint: DesignTokens.Colors.semanticArchive
		) {
			markArticles(Set([article]), statusKey: .starred, flag: !isArchived)
		})
		let primary = ActionMenuGroup(items: primaryItems)

		let share = ActionMenuGroup(items: [
			ActionMenuItem(
				title: NSLocalizedString("Share Article", comment: "Context: Share Article"),
				systemImage: "square.and.arrow.up",
				isEnabled: hasURL
			) { [weak self] in
				self?.shareArticle(article)
			},
			ActionMenuItem(
				title: NSLocalizedString("Copy Link", comment: "Context: Copy Link"),
				systemImage: "doc.on.doc",
				isEnabled: hasURL
			) {
				if let urlString = article.preferredURL?.absoluteString {
					UIPasteboard.general.string = urlString
					Haptics.notify(.success)
				}
			},
			ActionMenuItem(
				title: NSLocalizedString("Open in Browser", comment: "Context: Open in Browser"),
				systemImage: "safari",
				isEnabled: hasURL
			) { [weak self] in
				if let url = article.preferredURL {
					self?.openURLInBrowser(url)
				}
			}
		])

		var groups = [primary, share]
		if article.canMoveToTrash {
			groups.append(ActionMenuGroup(items: [
				ActionMenuItem(
					title: NSLocalizedString("Move to Trash", comment: "Context: Move to Trash"),
					systemImage: "trash",
					isDestructive: true
				) { [weak self] in
					Task { @MainActor in
						try? await TrashRetentionManager.shared.moveToTrash([article])
						Haptics.notify(.success)
						self?.activeTimelineController?.fetchAndDisplayArticles(animated: true)
					}
				}
			]))
		}
		return ActionMenuScreen(header: header, groups: groups)
	}

	private func buildSystemCollectionContextMenu(for kind: SystemCollectionKind) -> ActionMenuScreen {
		let count = kind.showsUnreadBadge ? kind.smartFeed.unreadCount : 0
		let subtitle: String? = count > 0 ? String(format: NSLocalizedString("%d unread", comment: "Unread count"), count) : nil
		let header = ActionMenuHeader(title: kind.title, subtitle: subtitle)

		var items: [ActionMenuItem] = [
			ActionMenuItem(
				title: NSLocalizedString("Open Articles", comment: "Context: Open Articles"),
				systemImage: kind.symbolName,
				iconTint: kind.semanticColor
			) { [weak self] in
				self?.openCollection(.system(kind))
			}
		]

		switch kind {
		case .inbox:
			items.append(ActionMenuItem(
				title: NSLocalizedString("Save a Link", comment: "Context: Save a Link"),
				systemImage: "link.badge.plus",
				iconTint: DesignTokens.Colors.semanticInbox
			) { [weak self] in
				self?.showSaveLink()
			})
			items.append(ActionMenuItem(
				title: NSLocalizedString("Mark All as Read", comment: "Context: Mark All as Read"),
				systemImage: "checkmark.circle",
				isEnabled: count > 0
			) { [weak self] in
				self?.markSystemCollectionAsRead(kind)
			})

		case .newsletter:
			items.append(ActionMenuItem(
				title: NSLocalizedString("Newsletter Settings", comment: "Context: Newsletter Settings"),
				systemImage: "envelope",
				iconTint: DesignTokens.Colors.semanticNewsletter
			) { [weak self] in
				self?.showNewsletterSettings()
			})
			items.append(ActionMenuItem(
				title: NSLocalizedString("Mark All as Read", comment: "Context: Mark All as Read"),
				systemImage: "checkmark.circle",
				isEnabled: count > 0
			) { [weak self] in
				self?.markSystemCollectionAsRead(kind)
			})

		case .unread:
			items.append(ActionMenuItem(
				title: NSLocalizedString("Mark All as Read", comment: "Context: Mark All as Read"),
				systemImage: "checkmark.circle",
				isEnabled: count > 0
			) { [weak self] in
				self?.markSystemCollectionAsRead(kind)
			})

		case .allArticles:
			items.append(ActionMenuItem(
				title: NSLocalizedString("Search", comment: "Context: Search"),
				systemImage: "magnifyingglass"
			) { [weak self] in
				self?.showGlobalSearch()
			})
			items.append(ActionMenuItem(
				title: NSLocalizedString("Mark All as Read", comment: "Context: Mark All as Read"),
				systemImage: "checkmark.circle"
			) { [weak self] in
				self?.markSystemCollectionAsRead(.unread)
			})

		case .archive:
			items.append(ActionMenuItem(
				title: NSLocalizedString("Search Archive", comment: "Context: Search Archive"),
				systemImage: "magnifyingglass"
			) { [weak self] in
				self?.openCollection(.system(.archive))
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
					self?.showScopedSearch()
				}
			})

		case .trash:
			items.append(ActionMenuItem(
				title: NSLocalizedString("Restore All", comment: "Context: Restore All"),
				systemImage: "arrow.uturn.backward",
				iconTint: DesignTokens.Colors.accentAction
			) { [weak self] in
				self?.restoreAllTrashedArticles()
			})
			items.append(ActionMenuItem(
				title: NSLocalizedString("Empty Trash", comment: "Context: Empty Trash"),
				systemImage: "trash",
				isDestructive: true
			) { [weak self] in
				self?.confirmEmptyTrash()
			})
		}

		return ActionMenuScreen(header: header, groups: [ActionMenuGroup(items: items)])
	}

	// MARK: - Submenus (Translation, Ordering & Grouping, Source Filter, Mark Old Articles Read)

	private func handleReaderTranslateTap() {
		TranslationSettingsStore.shared.syncConfigurationWithiCloud()
		if !TranslationSettingsStore.shared.isServiceConfigured {
			showTranslationSettings()
			return
		}
		activeReaderController?.translationController.toggleDefaultMode()
	}

	private func buildTranslationSubmenu() -> ActionMenuScreen {
		let controller = activeReaderController?.translationController
		let currentMode = controller?.currentMode ?? .original
		let progress = controller?.progressState ?? .idle
		let settings = TranslationSettingsStore.shared.config

		let modeItems: [ActionMenuItem] = ArticleTranslationMode.allCases.map { mode in
			ActionMenuItem(
				title: mode.displayName,
				systemImage: mode.symbolName,
				isSelected: mode == currentMode
			) { [weak controller] in
				controller?.setMode(mode)
			}
		}

		var actionItems = [ActionMenuItem]()
		if progress.isInProgress {
			actionItems.append(ActionMenuItem(
				title: NSLocalizedString("Cancel Translation", comment: "Menu: Cancel Translation"),
				systemImage: "xmark.circle",
				isDestructive: true
			) { [weak controller] in
				controller?.cancelTranslation()
			})
		} else {
			actionItems.append(ActionMenuItem(
				title: NSLocalizedString("Re-translate", comment: "Menu: Re-translate"),
				systemImage: "arrow.clockwise"
			) { [weak controller] in
				controller?.retranslate()
			})
		}

		actionItems.append(ActionMenuItem(
			title: NSLocalizedString("Translation Settings", comment: "Menu: Translation Settings"),
			systemImage: "gearshape"
		) { [weak self] in
			self?.showTranslationSettings()
		})

		let subtitle = "\(settings.providerKind.shortName) · \(TranslationTargetLanguage.label(forCode: settings.resolvedTargetLanguageCode))"
		return ActionMenuScreen(
			header: ActionMenuHeader(title: NSLocalizedString("Translate", comment: "Translate submenu header"), subtitle: subtitle),
			groups: [
				ActionMenuGroup(items: modeItems),
				ActionMenuGroup(items: actionItems)
			]
		)
	}

	private func buildOrderingGroupingSubmenu(isArchive: Bool) -> ActionMenuScreen {
		let currentOrder = AppDefaults.timelineOrderingMode
		let currentGroup = AppDefaults.timelineGroupingMode

		var orderItems: [ActionMenuItem] = [
			ActionMenuItem(
				title: TimelineOrderingMode.newestFirst.displayName,
				systemImage: "arrow.down",
				isSelected: currentOrder == .newestFirst
			) { [weak self] in
				AppDefaults.timelineOrderingMode = .newestFirst
				self?.activeTimelineController?.reloadFromPreferences()
			},
			ActionMenuItem(
				title: TimelineOrderingMode.oldestFirst.displayName,
				systemImage: "arrow.up",
				isSelected: currentOrder == .oldestFirst
			) { [weak self] in
				AppDefaults.timelineOrderingMode = .oldestFirst
				self?.activeTimelineController?.reloadFromPreferences()
			}
		]

		if isArchive {
			orderItems.append(ActionMenuItem(
				title: TimelineOrderingMode.recentlyArchived.displayName,
				systemImage: "archivebox",
				isSelected: currentOrder == .recentlyArchived
			) { [weak self] in
				AppDefaults.timelineOrderingMode = .recentlyArchived
				self?.activeTimelineController?.reloadFromPreferences()
			})
		}

		let groupItems: [ActionMenuItem] = TimelineGroupingMode.allCases.map { mode in
			let symbol: String
			switch mode {
			case .byDate: symbol = "calendar"
			case .bySource: symbol = "tray.2"
			case .none: symbol = "list.bullet"
			}
			return ActionMenuItem(
				title: mode.displayName,
				systemImage: symbol,
				isSelected: currentGroup == mode
			) { [weak self] in
				AppDefaults.timelineGroupingMode = mode
				self?.activeTimelineController?.reloadFromPreferences()
			}
		}

		return ActionMenuScreen(
			header: ActionMenuHeader(title: NSLocalizedString("Ordering & Grouping", comment: "Submenu header"), subtitle: nil),
			groups: [
				ActionMenuGroup(title: NSLocalizedString("Ordering", comment: "Ordering section"), items: orderItems),
				ActionMenuGroup(title: NSLocalizedString("Grouping", comment: "Grouping section"), items: groupItems)
			]
		)
	}

	private func buildSourceFilterSubmenu(for timeline: RillinkTimelineViewController) -> ActionMenuScreen {
		let current = timeline.sourceFilter
		let items = TimelineSourceFilter.allCases.map { filter -> ActionMenuItem in
			let icon: String
			let tint: UIColor?
			switch filter {
			case .all:
				icon = "tray.2"
				tint = DesignTokens.Colors.semanticAll
			case .rss:
				icon = "dot.radiowaves.up.forward"
				tint = DesignTokens.Colors.accentAction
			case .inbox:
				icon = "tray"
				tint = DesignTokens.Colors.semanticInbox
			case .newsletter:
				icon = "envelope"
				tint = DesignTokens.Colors.semanticNewsletter
			}
			return ActionMenuItem(
				title: filter.title,
				systemImage: icon,
				iconTint: tint,
				isSelected: current == filter
			) { [weak timeline] in
				timeline?.sourceFilter = filter
			}
		}
		return ActionMenuScreen(
			header: ActionMenuHeader(title: NSLocalizedString("Filter by Source", comment: "Source filter header"), subtitle: nil),
			groups: [ActionMenuGroup(items: items)]
		)
	}

	private func buildMarkOldArticlesSubmenu(scopeTitle: String, action: @escaping (Int) -> Void) -> ActionMenuScreen {
		let options: [(title: String, days: Int)] = [
			(NSLocalizedString("Older than 1 Day", comment: "1 day"), 1),
			(NSLocalizedString("Older than 3 Days", comment: "3 days"), 3),
			(NSLocalizedString("Older than 1 Week", comment: "1 week"), 7),
			(NSLocalizedString("Older than 2 Weeks", comment: "2 weeks"), 14),
			(NSLocalizedString("Older than 1 Month", comment: "1 month"), 30)
		]
		let items = options.map { opt in
			ActionMenuItem(title: opt.title, systemImage: "checkmark.circle") {
				action(opt.days)
			}
		}
		return ActionMenuScreen(
			header: ActionMenuHeader(
				title: NSLocalizedString("Mark Old Articles Read", comment: "Submenu title"),
				subtitle: scopeTitle
			),
			groups: [ActionMenuGroup(items: items)]
		)
	}

	// MARK: - Modal Presentations & Business Actions

	func showSaveLink(initialURL: String? = nil) {
		let hosting = UIHostingController(rootView: SaveReadLaterView(initialURL: initialURL))
		hosting.modalPresentationStyle = .formSheet
		rootViewController.present(hosting, animated: true)
	}

	func showAddFeed(initialFeed: String? = nil, initialFeedName: String? = nil) {
		let hosting = UIHostingController(rootView: AddFeedView(initialFeed: initialFeed, initialFeedName: initialFeedName))
		hosting.modalPresentationStyle = .formSheet
		rootViewController.present(hosting, animated: true)
	}

	func showAddFolder() {
		let hosting = UIHostingController(rootView: AddFolderView())
		hosting.modalPresentationStyle = .formSheet
		rootViewController.present(hosting, animated: true)
	}

	func showEditFolders() {
		let vc = RillinkEditFoldersViewController()
		vc.onRequestAddFolder = { [weak self] in
			self?.showAddFolder()
		}
		let nav = UINavigationController(rootViewController: vc)
		nav.modalPresentationStyle = .formSheet
		rootViewController.present(nav, animated: true)
	}

	func showSettings() {
		let settingsView = SettingsView(presentingViewController: rootViewController)
		let hosting = UIHostingController(rootView: settingsView)
		hosting.modalPresentationStyle = .formSheet
		rootViewController.present(hosting, animated: true)
	}

	func showNewsletterSettings() {
		let view = NavigationStack {
			IMAPNewsletterSettingsView()
				.toolbar {
					ToolbarItem(placement: .confirmationAction) {
						Button(NSLocalizedString("Done", comment: "Done")) { [weak rootViewController] in
							rootViewController?.dismiss(animated: true)
						}
					}
				}
		}
		let hosting = UIHostingController(rootView: view)
		hosting.modalPresentationStyle = .formSheet
		rootViewController.present(hosting, animated: true)
	}

	func showTranslationSettings() {
		let view = NavigationStack {
			TranslationSettingsView()
				.toolbar {
					ToolbarItem(placement: .confirmationAction) {
						Button(NSLocalizedString("Done", comment: "Done")) { [weak rootViewController] in
							rootViewController?.dismiss(animated: true)
						}
					}
				}
		}
		let hosting = UIHostingController(rootView: view)
		hosting.modalPresentationStyle = .formSheet
		rootViewController.present(hosting, animated: true)
	}

	func showGlobalSearch() {
		let searchVC = RillinkSearchViewController(
			scope: .global,
			onSelectArticle: { [weak self] article, list, isTrash in
				self?.openReader(session: ReadingSession(articles: list, startingAt: article, isTrash: isTrash))
			},
			onSelectFolder: { [weak self] folder in
				self?.openCollection(.folder(folder))
			},
			onSelectFeed: { [weak self] feed in
				self?.openCollection(.feed(feed))
			}
		)
		searchVC.modalPresentationStyle = .pageSheet
		rootViewController.present(searchVC, animated: true)
	}

	func showScopedSearch() {
		guard let timeline = activeTimelineController else {
			showGlobalSearch()
			return
		}
		let searchVC = RillinkSearchViewController(
			scope: .collection(title: timeline.collection.displayTitle, articles: timeline.currentArticles, isTrash: timeline.collection.isTrash),
			onSelectArticle: { [weak self] article, list, isTrash in
				self?.openReader(session: ReadingSession(articles: list, startingAt: article, isTrash: isTrash))
			}
		)
		searchVC.modalPresentationStyle = .pageSheet
		rootViewController.present(searchVC, animated: true)
	}

	func showFeedInspector(for feed: Feed) {
		let nav = UIStoryboard.inspector.instantiateViewController(identifier: "FeedInspectorNavigationViewController") as! UINavigationController
		if let inspector = nav.topViewController as? FeedInspectorViewController {
			inspector.feed = feed
		}
		nav.modalPresentationStyle = .formSheet
		rootViewController.present(nav, animated: true)
	}

	private var topPresenter: UIViewController {
		var presenter: UIViewController = rootViewController
		while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
			presenter = presented
		}
		return presenter
	}

	func addArticleToInbox(_ article: Article) {
		let extractedHTML: String? = (activeReaderController?.currentArticle?.articleID == article.articleID)
			? activeReaderController?.activeExtractedHTML
			: nil
		Task { @MainActor [weak self] in
			do {
				try await ReadLaterManager.shared.saveArticleToInbox(article, extractedHTML: extractedHTML)
				Haptics.notify(.success)
				self?.showToast(
					message: NSLocalizedString("Added to Inbox", comment: "Toast: Added to Inbox"),
					systemImage: "tray.and.arrow.down.fill",
					tint: DesignTokens.Colors.semanticInbox
				)
			} catch {
				Haptics.notify(.error)
				self?.showToast(
					message: NSLocalizedString("Couldn’t add to Inbox", comment: "Toast: Failed to add to Inbox"),
					systemImage: "exclamationmark.triangle.fill",
					tint: DesignTokens.Colors.destructive
				)
			}
		}
	}

	private func showToast(message: String, systemImage: String, tint: UIColor) {
		guard let containerView = rootViewController.view else {
			return
		}
		let toastTag = 98421
		containerView.viewWithTag(toastTag)?.removeFromSuperview()

		let pill = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
		pill.tag = toastTag
		pill.translatesAutoresizingMaskIntoConstraints = false
		pill.layer.cornerRadius = 18
		pill.clipsToBounds = true
		pill.layer.borderWidth = 0.5
		pill.layer.borderColor = DesignTokens.Colors.borderHairline.resolvedColor(with: containerView.traitCollection).cgColor
		pill.isUserInteractionEnabled = false

		let icon = UIImageView(image: UIImage(systemName: systemImage, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
		icon.tintColor = tint
		icon.contentMode = .scaleAspectFit

		let label = UILabel()
		label.text = message
		label.font = UIFont.systemFont(ofSize: 14, weight: .medium)
		label.textColor = DesignTokens.Colors.textPrimary

		let stack = UIStackView(arrangedSubviews: [icon, label])
		stack.axis = .horizontal
		stack.alignment = .center
		stack.spacing = 8
		stack.translatesAutoresizingMaskIntoConstraints = false

		pill.contentView.addSubview(stack)
		containerView.addSubview(pill)

		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: pill.contentView.topAnchor, constant: 10),
			stack.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor, constant: -10),
			stack.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 16),
			stack.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -16),

			pill.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
			pill.bottomAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.bottomAnchor, constant: -24)
		])

		pill.alpha = 0
		pill.transform = CGAffineTransform(translationX: 0, y: 12)
		UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
			pill.alpha = 1
			pill.transform = .identity
		} completion: { _ in
			UIView.animate(withDuration: 0.25, delay: 1.5, options: [.curveEaseIn]) {
				pill.alpha = 0
				pill.transform = CGAffineTransform(translationX: 0, y: 8)
			} completion: { _ in
				pill.removeFromSuperview()
			}
		}
	}

	func shareArticle(_ article: Article) {
		guard let rawURL = article.preferredURL,
			  let scheme = rawURL.scheme?.lowercased(),
			  !scheme.isEmpty else {
			return
		}

		let activityItem: Any
		if (scheme == "http" || scheme == "https"),
		   let components = URLComponents(url: rawURL, resolvingAgainstBaseURL: true),
		   let normalizedURL = components.url,
		   normalizedURL.host != nil {
			activityItem = normalizedURL
		} else if rawURL.host != nil {
			activityItem = rawURL
		} else {
			activityItem = rawURL.absoluteString
		}

		DispatchQueue.main.async { [weak self] in
			guard let self else {
				return
			}
			let presenter = self.topPresenter
			guard presenter.view.window != nil,
				  presenter.presentedViewController == nil else {
				return
			}
			let vc = UIActivityViewController(activityItems: [activityItem], applicationActivities: nil)
			if let popover = vc.popoverPresentationController {
				popover.sourceView = presenter.view
				popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
				popover.permittedArrowDirections = []
			}
			presenter.present(vc, animated: true)
		}
	}

	func openURLInBrowser(_ url: URL) {
		if AppDefaults.useSystemBrowser {
			UIApplication.shared.open(url, options: [:])
		} else if let safari = SFSafariViewController.safeSafariViewController(url) {
			safari.overrideUserInterfaceStyle = rootViewController.traitCollection.userInterfaceStyle
			rootViewController.present(safari, animated: true)
		}
	}

	private var isRefreshingSources = false

	func refreshAllSources(completion: (() -> Void)?) {
		guard !isRefreshingSources, !AccountManager.shared.refreshInProgress else {
			completion?()
			return
		}
		isRefreshingSources = true
		Task { @MainActor [weak self] in
			defer {
				self?.isRefreshingSources = false
				completion?()
			}
			_ = await AccountManager.shared.refreshAll(errorHandler: ErrorHandler.log)
			if SmartFeedsController.shared.shouldShowNewsletterFeed {
				_ = try? await NewsletterSyncManager.shared.syncNow()
			}
		}
	}

	// MARK: - Destructive / Confirmation & Bulk Helpers

	private func markOldArticlesReadGlobally(olderThanDays days: Int) {
		guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else {
			return
		}
		Task { @MainActor in
			let unread = await SmartFeedsController.shared.unreadFeed.fetchArticlesAsync()
			let targets = unread.filter { !$0.isTrashedArticle && $0.logicalDatePublished < cutoff }
			if !targets.isEmpty {
				markArticles(Set(targets), statusKey: .read, flag: true)
				Haptics.notify(.success)
			}
		}
	}

	private func markSystemCollectionAsRead(_ kind: SystemCollectionKind) {
		Task { @MainActor in
			let articles = await kind.smartFeed.fetchArticlesAsync()
			let unread = articles.filter { !$0.status.read && !$0.isTrashedArticle }
			if !unread.isEmpty {
				markArticles(Set(unread), statusKey: .read, flag: true)
				Haptics.notify(.success)
			}
		}
	}

	private func markFolderAsRead(_ folder: Folder) {
		Task { @MainActor in
			let articles = await folder.fetchUnreadArticlesAsync()
			if !articles.isEmpty {
				markArticles(articles, statusKey: .read, flag: true)
				Haptics.notify(.success)
			}
		}
	}

	private func restoreAllTrashedArticles() {
		Task { @MainActor [weak self] in
			let trashed = await SmartFeedsController.shared.trashFeed.fetchArticlesAsync()
			guard !trashed.isEmpty else {
				return
			}
			try? await TrashRetentionManager.shared.restoreFromTrash(Array(trashed))
			Haptics.notify(.success)
			self?.activeTimelineController?.fetchAndDisplayArticles(animated: true)
		}
	}

	private func confirmEmptyTrash() {
		let alert = UIAlertController(
			title: NSLocalizedString("Empty Trash?", comment: "Empty trash title"),
			message: NSLocalizedString("All articles in Trash will be permanently deleted.", comment: "Empty trash message"),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("Empty Trash", comment: "Confirm empty trash"), style: .destructive) { [weak self] _ in
			Task { @MainActor in
				_ = try? await TrashRetentionManager.shared.emptyTrash()
				Haptics.notify(.success)
				self?.activeTimelineController?.fetchAndDisplayArticles(animated: true)
			}
		})
		rootViewController.present(alert, animated: true)
	}

	private func promptRenameFolder(_ folder: Folder) {
		let alert = UIAlertController(
			title: NSLocalizedString("Rename Folder", comment: "Rename folder"),
			message: nil,
			preferredStyle: .alert
		)
		alert.addTextField { field in
			field.text = folder.nameForDisplay
			field.autocapitalizationType = .words
		}
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("Rename", comment: "Rename"), style: .default) { [weak self] _ in
			guard let name = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
				  !name.isEmpty,
				  let account = folder.account else {
				return
			}
			Task { @MainActor in
				try? await account.renameFolder(folder, to: name)
				self?.homeViewController.reloadData(animated: true)
			}
		})
		rootViewController.present(alert, animated: true)
	}

	private func confirmDeleteFolder(_ folder: Folder) {
		let alert = UIAlertController(
			title: String(format: NSLocalizedString("Delete “%@”?", comment: "Delete folder"), folder.nameForDisplay),
			message: NSLocalizedString("You can keep the subscriptions as unfiled feeds or unsubscribe from all feeds in this folder.", comment: "Delete folder options"),
			preferredStyle: .actionSheet
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Delete Folder (Keep Feeds)", comment: "Keep feeds"), style: .default) { [weak self] _ in
			guard let account = folder.account else {
				return
			}
			let feeds = Array(folder.topLevelFeeds)
			Task { @MainActor in
				for feed in feeds {
					await withCheckedContinuation { continuation in
						account.moveFeed(feed, from: folder, to: account) { _ in
							continuation.resume()
						}
					}
				}
				account.removeFolder(folder) { _ in
					Task { @MainActor in
						self?.homeViewController.reloadData(animated: true)
					}
				}
			}
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Delete Folder & Unsubscribe", comment: "Delete all"), style: .destructive) { [weak self] _ in
			folder.account?.removeFolder(folder) { _ in
				Task { @MainActor in
					self?.homeViewController.reloadData(animated: true)
				}
			}
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		if let popover = alert.popoverPresentationController {
			popover.sourceView = rootViewController.view
			popover.sourceRect = CGRect(x: rootViewController.view.bounds.midX, y: rootViewController.view.bounds.midY, width: 1, height: 1)
		}
		rootViewController.present(alert, animated: true)
	}

	private func promptMoveFeedToFolder(_ feed: Feed) {
		guard let account = feed.account else {
			return
		}
		let currentParent: Container = account.folders?.first(where: { $0.has(feed) }) ?? account
		let alert = UIAlertController(
			title: NSLocalizedString("Move to Folder", comment: "Move feed to folder"),
			message: nil,
			preferredStyle: .actionSheet
		)
		if currentParent !== account {
			alert.addAction(UIAlertAction(title: NSLocalizedString("Unfiled Feeds", comment: "Top-level feeds"), style: .default) { _ in
				account.moveFeed(feed, from: currentParent, to: account) { _ in }
			})
		}
		for folder in (account.folders ?? []).sorted(by: { $0.nameForDisplay < $1.nameForDisplay }) {
			if let currentFolder = currentParent as? Folder, currentFolder.folderID == folder.folderID {
				continue
			}
			alert.addAction(UIAlertAction(title: folder.nameForDisplay, style: .default) { _ in
				account.moveFeed(feed, from: currentParent, to: folder) { _ in }
			})
		}
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		if let popover = alert.popoverPresentationController {
			popover.sourceView = rootViewController.view
			popover.sourceRect = CGRect(x: rootViewController.view.bounds.midX, y: rootViewController.view.bounds.midY, width: 1, height: 1)
		}
		rootViewController.present(alert, animated: true)
	}

	private func confirmUnsubscribe(feed: Feed) {
		let alert = UIAlertController(
			title: String(format: NSLocalizedString("Unsubscribe from “%@”?", comment: "Unsubscribe confirmation"), feed.nameForDisplay),
			message: NSLocalizedString("Archived articles from this subscription will remain saved.", comment: "Archive preserved note"),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("Unsubscribe", comment: "Unsubscribe"), style: .destructive) { [weak self] _ in
			guard let account = feed.account else {
				return
			}
			let parent: Container = account.folders?.first(where: { $0.has(feed) }) ?? account
			account.removeFeed(feed, from: parent) { _ in
				Task { @MainActor in
					if case .feed(let current) = self?.activeTimelineController?.collection, current.feedID == feed.feedID {
						self?.navController.popViewController(animated: true)
					}
					self?.homeViewController.reloadData(animated: true)
				}
			}
		})
		rootViewController.present(alert, animated: true)
	}

	// MARK: - External Deep Links, Notifications & Lifecycle Bridges

	func dismissIfLaunchingFromExternalAction() {
		rootViewController.dismissOverlay(animated: false)
		if rootViewController.presentedViewController != nil {
			rootViewController.dismiss(animated: true)
		}
	}

	func importTheme(filename: String) {
		let presenter = rootViewController.presentedViewController ?? rootViewController
		do {
			try ArticleThemeImporter.importTheme(controller: presenter, url: URL(fileURLWithPath: filename))
		} catch {
			ErrorHandler.present(presenter)(error)
		}
	}

	func openSystemCollection(_ kind: SystemCollectionKind, articleID: String? = nil) {
		dismissIfLaunchingFromExternalAction()
		navController.popToRootViewController(animated: false)
		openCollection(.system(kind), animated: false)
		if let articleID {
			Task { @MainActor [weak self] in
				let articles = Array(await kind.smartFeed.fetchArticlesAsync()).sorted { $0.logicalDatePublished > $1.logicalDatePublished }
				if let target = articles.first(where: { $0.articleID == articleID }) {
					self?.openReader(session: ReadingSession(articles: articles, startingAt: target, isTrash: kind == .trash), animated: true)
				}
			}
		}
	}

	func openFirstUnread() {
		dismissIfLaunchingFromExternalAction()
		Task { @MainActor [weak self] in
			let unread = Array(await SmartFeedsController.shared.unreadFeed.fetchArticlesAsync())
				.filter { !$0.isTrashedArticle }
				.sorted { $0.logicalDatePublished > $1.logicalDatePublished }
			guard let first = unread.first else {
				self?.openSystemCollection(.unread)
				return
			}
			self?.navController.popToRootViewController(animated: false)
			self?.openCollection(.system(.unread), animated: false)
			self?.openReader(session: ReadingSession(articles: unread, startingAt: first, isTrash: false), animated: true)
		}
	}

	func handle(_ response: UNNotificationResponse) {
		let userInfo = response.notification.request.content.userInfo
		guard let articlePath = userInfo[UserInfoKey.articlePath] as? [AnyHashable: Any],
			  let accountID = articlePath[ArticlePathKey.accountID] as? String,
			  let articleID = articlePath[ArticlePathKey.articleID] as? String,
			  let account = AccountManager.shared.existingAccount(accountID: accountID) else {
			return
		}
		Task { @MainActor [weak self] in
			let fetched = await account.fetchArticlesAsync(.articleIDs([articleID]))
			guard let article = fetched.first else {
				return
			}
			self?.dismissIfLaunchingFromExternalAction()
			self?.openReader(session: ReadingSession(articles: [article], startingAt: article, isTrash: article.isTrashedArticle), animated: true)
		}
	}

	func handle(_ userActivity: NSUserActivity) {
		guard let articlePath = userActivity.userInfo?[UserInfoKey.articlePath] as? [AnyHashable: Any],
			  let accountID = articlePath[ArticlePathKey.accountID] as? String,
			  let articleID = articlePath[ArticlePathKey.articleID] as? String,
			  let account = AccountManager.shared.existingAccount(accountID: accountID) else {
			return
		}
		Task { @MainActor [weak self] in
			let fetched = await account.fetchArticlesAsync(.articleIDs([articleID]))
			guard let article = fetched.first else {
				return
			}
			self?.dismissIfLaunchingFromExternalAction()
			self?.openReader(session: ReadingSession(articles: [article], startingAt: article, isTrash: article.isTrashedArticle), animated: true)
		}
	}

	func didEnterBackground() {}
	func suspend() {}
	func cleanUp(conditional: Bool) {}
}
