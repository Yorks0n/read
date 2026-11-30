//
//  SystemCollectionDelegates.swift
//  NetNewsWire
//
//  Smart feed delegates for Rillink V1.0 system collections:
//  Inbox, Newsletter, All Articles, and Trash.
//

import Foundation
import RSCore
import Articles
import ArticlesDatabase
import Account
import Images

@MainActor struct InboxFeedDelegate: SmartFeedDelegate {

	var sidebarItemID: SidebarItemIdentifier? {
		SidebarItemIdentifier.smartFeed(String(describing: InboxFeedDelegate.self))
	}

	let nameForDisplay = NSLocalizedString("Inbox", comment: "Inbox system collection")
	let fetchType: FetchType = .feedIDs([])

	var smallIcon: IconImage? {
		Assets.Images.inboxFeed
	}

	func fetchArticles() -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter(\.isReadLaterFeed).map(\.feedID))
			if !feedIDs.isEmpty {
				// Archived (starred) Read Later items move out of Inbox into Archive while keeping
				// their backing storage and CloudKit record intact.
				let articles = account.fetchArticles(.feedIDs(feedIDs)).filter { !$0.status.starred }
				result.formUnion(articles)
			}
		}
		return result
	}

	func fetchArticlesAsync() async -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter(\.isReadLaterFeed).map(\.feedID))
			if !feedIDs.isEmpty {
				let articles = await account.fetchArticlesAsync(.feedIDs(feedIDs))
				result.formUnion(articles.filter { !$0.status.starred })
			}
		}
		return result
	}

	func fetchUnreadCount(account: Account) async -> Int {
		let feedIDs = Set(account.flattenedFeeds().filter(\.isReadLaterFeed).map(\.feedID))
		guard !feedIDs.isEmpty else {
			return 0
		}
		return await account.fetchUnstarredUnreadCountAsync(feedIDs: feedIDs)
	}
}

@MainActor struct NewsletterFeedDelegate: SmartFeedDelegate {

	var sidebarItemID: SidebarItemIdentifier? {
		SidebarItemIdentifier.smartFeed(String(describing: NewsletterFeedDelegate.self))
	}

	let nameForDisplay = NSLocalizedString("Newsletter", comment: "Newsletter system collection")
	let fetchType: FetchType = .feedIDs([])

	var smallIcon: IconImage? {
		Assets.Images.newsletterFeed
	}

	func fetchArticles() -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter(\.isNewsletterFeed).map(\.feedID))
			if !feedIDs.isEmpty {
				result.formUnion(account.fetchArticles(.feedIDs(feedIDs)))
			}
		}
		return result
	}

	func fetchArticlesAsync() async -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter(\.isNewsletterFeed).map(\.feedID))
			if !feedIDs.isEmpty {
				let articles = await account.fetchArticlesAsync(.feedIDs(feedIDs))
				result.formUnion(articles)
			}
		}
		return result
	}

	func fetchUnreadCount(account: Account) async -> Int {
		account.flattenedFeeds()
			.filter(\.isNewsletterFeed)
			.reduce(0) { $0 + account.unreadCount(for: $1) }
	}
}

@MainActor struct AllArticlesFeedDelegate: SmartFeedDelegate {

	var sidebarItemID: SidebarItemIdentifier? {
		SidebarItemIdentifier.smartFeed(String(describing: AllArticlesFeedDelegate.self))
	}

	let nameForDisplay = NSLocalizedString("All Articles", comment: "All Articles system collection")
	let fetchType: FetchType = .feedIDs([])

	var smallIcon: IconImage? {
		Assets.Images.allArticlesFeed
	}

	func fetchArticles() -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter { !$0.isTrashFeed }.map(\.feedID))
			if !feedIDs.isEmpty {
				result.formUnion(account.fetchArticles(.feedIDs(feedIDs)))
			}
		}
		return result
	}

	func fetchArticlesAsync() async -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter { !$0.isTrashFeed }.map(\.feedID))
			if !feedIDs.isEmpty {
				let articles = await account.fetchArticlesAsync(.feedIDs(feedIDs))
				result.formUnion(articles)
			}
		}
		return result
	}

	func fetchUnreadCount(account: Account) async -> Int {
		// All Articles does not display a redundant unread badge in the sidebar (Section 2.1).
		0
	}
}

@MainActor struct TrashFeedDelegate: SmartFeedDelegate {

	var sidebarItemID: SidebarItemIdentifier? {
		SidebarItemIdentifier.smartFeed(String(describing: TrashFeedDelegate.self))
	}

	let nameForDisplay = NSLocalizedString("Trash", comment: "Trash system collection")
	let fetchType: FetchType = .feedIDs([])

	var smallIcon: IconImage? {
		Assets.Images.trashFeed
	}

	func fetchArticles() -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter(\.isTrashFeed).map(\.feedID))
			if !feedIDs.isEmpty {
				result.formUnion(account.fetchArticles(.feedIDs(feedIDs)))
			}
		}
		return result
	}

	func fetchArticlesAsync() async -> Set<Article> {
		var result = Set<Article>()
		for account in AccountManager.shared.activeAccounts {
			let feedIDs = Set(account.flattenedFeeds().filter(\.isTrashFeed).map(\.feedID))
			if !feedIDs.isEmpty {
				let articles = await account.fetchArticlesAsync(.feedIDs(feedIDs))
				result.formUnion(articles)
			}
		}
		return result
	}

	func fetchUnreadCount(account: Account) async -> Int {
		0
	}
}
