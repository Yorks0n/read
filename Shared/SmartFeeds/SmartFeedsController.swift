//
//  SmartFeedsController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 12/16/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import Foundation
import RSCore
import Account

@MainActor final class SmartFeedsController: DisplayNameProvider, ContainerIdentifiable {
	nonisolated let containerID: ContainerIdentifier? = ContainerIdentifier.smartFeedController

	public static let shared = SmartFeedsController()

	let nameForDisplay = NSLocalizedString("Rillink", comment: "System collections sidebar header")

	var smartFeeds = [SidebarItem]()
	let inboxFeed = SmartFeed(delegate: InboxFeedDelegate())
	let newsletterFeed = SmartFeed(delegate: NewsletterFeedDelegate())
	let todayFeed = SmartFeed(delegate: TodayFeedDelegate())
	let unreadFeed = UnreadFeed()
	let allArticlesFeed = SmartFeed(delegate: AllArticlesFeedDelegate())
	let starredFeed = SmartFeed(delegate: StarredFeedDelegate())
	let trashFeed = SmartFeed(delegate: TrashFeedDelegate())

	/// Alias for Archive collection (backed by starred persistence + ArchiveStorage).
	var archiveFeed: SmartFeed { starredFeed }

	/// Newsletter collection shows automatically when IMAP email is configured (Section 2.2).
	var shouldShowNewsletterFeed: Bool {
		let cfg = NewsletterSyncManager.shared.config
		if cfg.isEnabled && !cfg.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return true
		}
		return false
	}

	/// The smart feeds shown in the sidebar / Home. All smart feeds exist regardless.
	var shownSmartFeeds: [SidebarItem] {
		var feeds: [SidebarItem] = [inboxFeed]
		if shouldShowNewsletterFeed {
			feeds.append(newsletterFeed)
		}
		feeds.append(unreadFeed)
		if AppDefaults.showAllArticlesFeed {
			feeds.append(allArticlesFeed)
		}
		feeds.append(starredFeed)
		feeds.append(trashFeed)
		return feeds
	}

	func isShown(_ smartFeed: SidebarItem) -> Bool {
		shownSmartFeeds.contains { $0.sidebarItemID == smartFeed.sidebarItemID }
	}

	private init() {
		self.smartFeeds = [inboxFeed, newsletterFeed, unreadFeed, allArticlesFeed, starredFeed, trashFeed]

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleNewsletterConfigDidSync(_:)),
			name: .newsletterConfigurationDidSync,
			object: nil
		)
	}

	@objc private func handleNewsletterConfigDidSync(_ notification: Notification) {
		NotificationCenter.default.post(name: .sidebarSmartFeedsVisibilityDidChange, object: self)
	}

	func find(by identifier: SidebarItemIdentifier) -> PseudoFeed? {
		switch identifier {
		case .smartFeed(let stringIdentifier):
			switch stringIdentifier {
			case String(describing: InboxFeedDelegate.self):
				return inboxFeed
			case String(describing: NewsletterFeedDelegate.self):
				return newsletterFeed
			case String(describing: TodayFeedDelegate.self):
				return todayFeed
			case String(describing: UnreadFeed.self):
				return unreadFeed
			case String(describing: AllArticlesFeedDelegate.self):
				return allArticlesFeed
			case String(describing: StarredFeedDelegate.self):
				return starredFeed
			case String(describing: TrashFeedDelegate.self):
				return trashFeed
			default:
				return nil
			}
		default:
			return nil
		}
	}
}
