//
//  SyntheticFeed.swift
//  Account
//

import Foundation
import Articles
import ArticlesDatabase
import RSParser

/// Implemented by the app / EmailImporter integration layer to pull newsletter emails
/// into an account's synthetic newsletter feed during refresh cycles.
@MainActor public protocol NewsletterFeedRefresher: AnyObject {
	func refreshNewsletterFeed(for account: Account) async
}

public extension Feed {

	nonisolated var isSynthetic: Bool {
		SyntheticFeedIdentifier.isSyntheticFeedID(url)
	}

	nonisolated var isReadLaterFeed: Bool {
		SyntheticFeedIdentifier.isReadLaterFeedID(url)
	}

	nonisolated var isNewsletterFeed: Bool {
		SyntheticFeedIdentifier.isNewsletterFeedID(url)
	}

	nonisolated var isTrashFeed: Bool {
		SyntheticFeedIdentifier.isTrashFeedID(url)
	}
}

public extension Account {

	/// Ensures the account's Read Later synthetic feed exists, creating and syncing it if needed.
	@discardableResult
	func ensureReadLaterFeed(defaultName: String = NSLocalizedString("Read Later", comment: "Read Later synthetic feed name")) async throws -> Feed {
		try await ensureSyntheticFeed(url: SyntheticFeedIdentifier.defaultReadLaterFeedURL, defaultName: defaultName)
	}

	/// Ensures the account's unified Newsletters synthetic feed exists, creating and syncing it if needed.
	@discardableResult
	func ensureNewsletterFeed(defaultName: String = NSLocalizedString("Newsletters", comment: "Newsletters synthetic feed name")) async throws -> Feed {
		try await ensureSyntheticFeed(url: SyntheticFeedIdentifier.defaultNewsletterFeedURL, defaultName: defaultName)
	}

	/// Ensures the account's Trash synthetic feed exists, creating and syncing it if needed.
	@discardableResult
	func ensureTrashFeed(defaultName: String = NSLocalizedString("Trash", comment: "Trash synthetic feed name")) async throws -> Feed {
		try await ensureSyntheticFeed(url: SyntheticFeedIdentifier.defaultTrashFeedURL, defaultName: defaultName)
	}

	/// Ensures a synthetic feed with the given custom-scheme URL exists on this account.
	@discardableResult
	func ensureSyntheticFeed(url: String, defaultName: String) async throws -> Feed {
		guard SyntheticFeedIdentifier.isSyntheticFeedID(url) else {
			throw AccountError.invalidParameter
		}
		if let existing = existingFeed(withURL: url) {
			if type == .cloudKit, existing.externalID == nil, let cloudKitDelegate = delegate as? CloudKitAccountDelegate {
				await cloudKitDelegate.ensureSyntheticFeedSyncedToCloud(existing)
			}
			return existing
		}
		guard type == .onMyMac || type == .cloudKit else {
			throw AccountError.invalidParameter
		}

		if let cloudKitDelegate = delegate as? CloudKitAccountDelegate {
			return try await cloudKitDelegate.createSyntheticFeed(url: url, name: defaultName)
		}

		let feed = createFeed(with: defaultName, url: url, feedID: url, homePageURL: nil)
		feed.editedName = defaultName
		addFeedToTreeAtTopLevel(feed)
		return feed
	}

	/// Ensures a local synthetic feed exists in the account's feed tree (e.g. when synced articles
	/// arrive from CloudKit Articles zone before Account zone has delivered the synthetic feed record).
	@discardableResult
	func ensureLocalSyntheticFeedIfNeeded(feedURL: String) -> Feed? {
		guard SyntheticFeedIdentifier.isSyntheticFeedID(feedURL) else {
			return nil
		}
		if let existing = existingFeed(withURL: feedURL) {
			return existing
		}
		let defaultName: String
		if SyntheticFeedIdentifier.isReadLaterFeedID(feedURL) {
			defaultName = NSLocalizedString("Read Later", comment: "Read Later synthetic feed name")
		} else if SyntheticFeedIdentifier.isNewsletterFeedID(feedURL) {
			defaultName = NSLocalizedString("Newsletters", comment: "Newsletters synthetic feed name")
		} else if SyntheticFeedIdentifier.isTrashFeedID(feedURL) {
			defaultName = NSLocalizedString("Trash", comment: "Trash synthetic feed name")
		} else {
			defaultName = feedURL
		}
		let feed = createFeed(with: defaultName, url: feedURL, feedID: feedURL, homePageURL: nil)
		feed.editedName = defaultName
		addFeedToTreeAtTopLevel(feed)
		updateUnreadCounts(feeds: Set([feed]))
		return feed
	}

	/// Inserts or updates synthetic articles (Read Later / Newsletters / Trash) without purging older entries,
	/// and triggers immediate iCloud sync when backed by CloudKit.
	///
	/// When `markUnread` is `true` (e.g. explicitly saving a Read Later link), any preserved read status
	/// from an earlier copy (such as one previously read and moved to Trash) is reset to unread, and any
	/// matching duplicate copy sitting in Trash is removed.
	@discardableResult
	func saveSyntheticItems(
		_ parsedItems: Set<ParsedItem>,
		toFeedURL feedURL: String,
		defaultFeedName: String,
		forceSyncIfUnchanged: Bool = false,
		markUnread: Bool = false
	) async throws -> ArticleChanges {
		guard !parsedItems.isEmpty else {
			return ArticleChanges()
		}
		let feed = try await ensureSyntheticFeed(url: feedURL, defaultName: defaultFeedName)
		let changes = await updateAsync(feedID: feed.feedID, parsedItems: parsedItems, deleteOlder: false)

		let savedArticleIDs = Set(parsedItems.map { Article.calculatedArticleID(feedID: feed.feedID, uniqueID: $0.uniqueID) })
		var unmarkedIDs = Set<String>()
		if markUnread {
			unmarkedIDs = await updateStatusesAsync(articleIDs: savedArticleIDs, statusKey: .read, flag: false)
			if !unmarkedIDs.isEmpty {
				updateUnreadCounts(feeds: Set([feed]))
			}
		}

		if markUnread && !SyntheticFeedIdentifier.isTrashFeedID(feed.feedID),
		   let trashFeed = existingFeed(withURL: SyntheticFeedIdentifier.defaultTrashFeedURL) {
			let candidateTrashIDs = Set(parsedItems.map { item in
				let trashUniqueID = SyntheticFeedIdentifier.makeTrashUniqueID(originalFeedID: feed.feedID, originalUniqueID: item.uniqueID)
				return Article.calculatedArticleID(feedID: trashFeed.feedID, uniqueID: trashUniqueID)
			})
			let existingTrashArticles = await fetchArticlesAsync(.articleIDs(candidateTrashIDs))
			let existingTrashIDs = Set(existingTrashArticles.map(\.articleID))
			if !existingTrashIDs.isEmpty {
				try? await deleteSyntheticArticles(articleIDs: existingTrashIDs)
			}
		}

		if let cloudKitDelegate = delegate as? CloudKitAccountDelegate {
			let hasChangedArticles = !(changes.new?.isEmpty ?? true) || !(changes.updated?.isEmpty ?? true)
			if hasChangedArticles {
				await cloudKitDelegate.syncSyntheticArticleChanges(changes)
				let extraIDs = unmarkedIDs.subtracting(Set((changes.new ?? []).map(\.articleID)).union((changes.updated ?? []).map(\.articleID)))
				if !extraIDs.isEmpty {
					await cloudKitDelegate.syncSyntheticArticleIDs(extraIDs)
				}
			} else if forceSyncIfUnchanged || !unmarkedIDs.isEmpty {
				await cloudKitDelegate.syncSyntheticArticleIDs(savedArticleIDs)
			}
		}

		return changes
	}

	/// Migrates any Read Later (Inbox) articles trapped in this local account into `destinationAccount`
	/// (typically the active iCloud account), preserving read/starred statuses, then removes the local copies.
	@discardableResult
	func migrateReadLaterArticles(to destinationAccount: Account) async throws -> Int {
		guard self !== destinationAccount,
			  type == .onMyMac,
			  destinationAccount.type == .cloudKit else {
			return 0
		}

		let localReadLaterFeeds = flattenedFeeds().filter(\.isReadLaterFeed)
		guard !localReadLaterFeeds.isEmpty else {
			return 0
		}

		let localFeedIDs = Set(localReadLaterFeeds.map(\.feedID))
		let localArticles = await fetchArticlesAsync(.feedIDs(localFeedIDs))
		guard !localArticles.isEmpty else {
			return 0
		}

		let targetFeedURL = SyntheticFeedIdentifier.defaultReadLaterFeedURL
		let items = Set(localArticles.map { article in
			Self.makeParsedItem(
				from: article,
				targetFeedURL: targetFeedURL,
				uniqueID: article.uniqueID,
				dateModifiedOverride: nil
			)
		})

		_ = try await destinationAccount.saveSyntheticItems(
			items,
			toFeedURL: targetFeedURL,
			defaultFeedName: NSLocalizedString("Read Later", comment: "Read Later synthetic feed name"),
			forceSyncIfUnchanged: true
		)

		let readArticleIDs = Set(localArticles.filter(\.status.read).map {
			Article.calculatedArticleID(feedID: targetFeedURL, uniqueID: $0.uniqueID)
		})
		if !readArticleIDs.isEmpty {
			try? await destinationAccount.markArticles(articleIDs: readArticleIDs, statusKey: .read, flag: true)
		}

		let starredArticleIDs = Set(localArticles.filter(\.status.starred).map {
			Article.calculatedArticleID(feedID: targetFeedURL, uniqueID: $0.uniqueID)
		})
		if !starredArticleIDs.isEmpty {
			try? await destinationAccount.markArticles(articleIDs: starredArticleIDs, statusKey: .starred, flag: true)
		}

		await delete(articleIDs: Set(localArticles.map(\.articleID)))
		for feed in localReadLaterFeeds {
			removeAllInstancesOfFeedFromTreeAtAllLevels(feed)
		}

		return localArticles.count
	}

	/// Moves Read Later or Newsletter articles into this account's synced Trash feed,
	/// marking them read so they never inflate unread counts, and deletes the originals locally and in iCloud.
	func moveSyntheticArticlesToTrash(_ articles: [Article], trashedAt: Date = Date()) async throws {
		let movable = articles.filter { $0.accountID == accountID && $0.canMoveToTrash }
		guard !movable.isEmpty else {
			return
		}

		let trashFeed = try await ensureTrashFeed()
		let trashItems = Set(movable.map { article in
			Self.makeParsedItem(
				from: article,
				targetFeedURL: trashFeed.url,
				uniqueID: SyntheticFeedIdentifier.makeTrashUniqueID(originalFeedID: article.feedID, originalUniqueID: article.uniqueID),
				dateModifiedOverride: trashedAt
			)
		})

		let changes = await updateAsync(feedID: trashFeed.feedID, parsedItems: trashItems, deleteOlder: false)
		let insertedIDs = Set((changes.new ?? []).map(\.articleID)).union((changes.updated ?? []).map(\.articleID))
		if !insertedIDs.isEmpty {
			_ = await updateStatusesAsync(articleIDs: insertedIDs, statusKey: .read, flag: true)
			_ = await updateStatusesAsync(articleIDs: insertedIDs, statusKey: .starred, flag: false)
		}

		if let cloudKitDelegate = delegate as? CloudKitAccountDelegate {
			await cloudKitDelegate.syncSyntheticArticleChanges(changes)
		}

		try await deleteSyntheticArticles(articleIDs: Set(movable.map(\.articleID)))
	}

	/// Restores trashed articles back to their original Read Later or Newsletters feed,
	/// then removes them from Trash locally and in iCloud.
	func restoreTrashedArticles(_ articles: [Article]) async throws {
		let trashed = articles.filter { $0.accountID == accountID && $0.isTrashedArticle }
		guard !trashed.isEmpty else {
			return
		}

		var itemsByOriginalFeed = [String: Set<ParsedItem>]()
		for article in trashed {
			let parsed = SyntheticFeedIdentifier.parseTrashUniqueID(article.uniqueID)
			let targetFeedURL = parsed?.originalFeedID ?? SyntheticFeedIdentifier.defaultReadLaterFeedURL
			let originalUniqueID = parsed?.originalUniqueID ?? article.uniqueID
			let item = Self.makeParsedItem(
				from: article,
				targetFeedURL: targetFeedURL,
				uniqueID: originalUniqueID,
				dateModifiedOverride: nil
			)
			itemsByOriginalFeed[targetFeedURL, default: []].insert(item)
		}

		for (feedURL, items) in itemsByOriginalFeed {
			let defaultName = SyntheticFeedIdentifier.isNewsletterFeedID(feedURL)
				? NSLocalizedString("Newsletters", comment: "Newsletters synthetic feed name")
				: NSLocalizedString("Read Later", comment: "Read Later synthetic feed name")
			_ = try await saveSyntheticItems(items, toFeedURL: feedURL, defaultFeedName: defaultName)
		}

		try await deleteSyntheticArticles(articleIDs: Set(trashed.map(\.articleID)))
	}

	/// Permanently deletes all articles in Trash whose `trashedAt` timestamp (`dateModified ?? status.dateArrived`)
	/// is older than `days` days — removing both local SQLite storage and iCloud CloudKit records/assets.
	@discardableResult
	func purgeExpiredTrashArticles(olderThanDays days: Int, referenceDate: Date = Date()) async throws -> Int {
		guard days > 0, let trashFeed = existingFeed(withURL: SyntheticFeedIdentifier.defaultTrashFeedURL) else {
			return 0
		}

		let cutoff = referenceDate.addingTimeInterval(-TimeInterval(days) * 24 * 60 * 60)
		let trashedArticles = await fetchArticlesAsync(.feed(trashFeed))
		let expiredIDs = Set(trashedArticles.compactMap { article -> String? in
			let trashedDate = article.dateModified ?? article.status.dateArrived
			return trashedDate < cutoff ? article.articleID : nil
		})

		guard !expiredIDs.isEmpty else {
			return 0
		}

		try await deleteSyntheticArticles(articleIDs: expiredIDs)
		return expiredIDs.count
	}

	/// Permanently empties all articles in Trash locally and in iCloud.
	@discardableResult
	func emptyTrash() async throws -> Int {
		guard let trashFeed = existingFeed(withURL: SyntheticFeedIdentifier.defaultTrashFeedURL) else {
			return 0
		}
		let trashedArticles = await fetchArticlesAsync(.feed(trashFeed))
		let allIDs = Set(trashedArticles.map(\.articleID))
		guard !allIDs.isEmpty else {
			return 0
		}
		try await deleteSyntheticArticles(articleIDs: allIDs)
		return allIDs.count
	}

	/// Permanently deletes synthetic articles locally and propagates deletion to CloudKit (status + content + CKAsset).
	func deleteSyntheticArticles(articleIDs: Set<String>) async throws {
		guard !articleIDs.isEmpty else {
			return
		}
		if let cloudKitDelegate = delegate as? CloudKitAccountDelegate {
			try await cloudKitDelegate.deleteSyntheticArticles(articleIDs: articleIDs)
		} else {
			await delete(articleIDs: articleIDs)
		}
	}

	private static func makeParsedItem(
		from article: Article,
		targetFeedURL: String,
		uniqueID: String,
		dateModifiedOverride: Date?
	) -> ParsedItem {
		let parsedAuthors: Set<ParsedAuthor>?
		if let authors = article.authors, !authors.isEmpty {
			parsedAuthors = Set(authors.map {
				ParsedAuthor(name: $0.name, url: $0.url, avatarURL: $0.avatarURL, emailAddress: $0.emailAddress)
			})
		} else {
			parsedAuthors = nil
		}

		return ParsedItem(
			syncServiceID: nil,
			uniqueID: uniqueID,
			feedURL: targetFeedURL,
			url: article.rawLink,
			externalURL: article.rawExternalLink,
			title: article.title,
			language: nil,
			contentHTML: article.contentHTML,
			contentText: article.contentText,
			markdown: article.markdown,
			summary: article.summary,
			imageURL: article.rawImageLink,
			thumbnailURL: article.rawThumbnailLink,
			bannerImageURL: article.rawImageLink,
			datePublished: article.datePublished,
			dateModified: dateModifiedOverride ?? article.dateModified,
			authors: parsedAuthors,
			tags: nil,
			attachments: nil
		)
	}
}
