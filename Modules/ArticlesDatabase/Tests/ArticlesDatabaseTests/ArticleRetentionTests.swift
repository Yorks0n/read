//
//  ArticleRetentionTests.swift
//  ArticlesDatabaseTests
//

import Foundation
import Testing
import Articles
import RSParser
@testable import ArticlesDatabase

@MainActor @Suite final class ArticleRetentionTests {

	@Test func defaultPolicyMatchesNewsExplorerDefaults() {
		let policy = ArticleRetentionPolicy.default
		#expect(policy.unreadRetention == .forever)
		#expect(policy.readRetention == .days30)
	}

	@Test func policyRulesProtectStarredAndSyntheticArticles() {
		let now = Date()
		let oldDate = now.addingTimeInterval(-TimeInterval(400 * 24 * 60 * 60))
		let policy = ArticleRetentionPolicy(unreadRetention: .days7, readRetention: .days1)

		#expect(policy.shouldRetain(read: true, starred: true, isSynthetic: false, dateArrived: oldDate, referenceDate: now))
		#expect(policy.shouldRetain(read: true, starred: false, isSynthetic: true, dateArrived: oldDate, referenceDate: now))
		#expect(!policy.shouldRetain(read: true, starred: false, isSynthetic: false, dateArrived: oldDate, referenceDate: now))
		#expect(!policy.shouldRetain(read: false, starred: false, isSynthetic: false, dateArrived: oldDate, referenceDate: now))
	}

	@Test func purgeExpiredArticlesDeletesOldReadKeepsUnreadStarredAndSynthetic() async {
		let database = ArticlesDatabase(databaseFilePath: ":memory:", accountID: "retention-test", retentionStyle: .feedBased)
		let rssFeedID = "https://example.com/feed.xml"
		let readLaterFeedID = SyntheticFeedIdentifier.defaultReadLaterFeedURL
		let newsletterFeedID = SyntheticFeedIdentifier.defaultNewsletterFeedURL

		let rssReadItem = makeParsedItem(feedURL: rssFeedID, uniqueID: "rss-read")
		let rssUnreadItem = makeParsedItem(feedURL: rssFeedID, uniqueID: "rss-unread")
		let rssStarredItem = makeParsedItem(feedURL: rssFeedID, uniqueID: "rss-starred")
		let readLaterItem = makeParsedItem(feedURL: readLaterFeedID, uniqueID: "rl-read")
		let newsletterItem = makeParsedItem(feedURL: newsletterFeedID, uniqueID: "nl-read")

		_ = await database.updateAsync(parsedItems: [rssReadItem, rssUnreadItem, rssStarredItem], feedID: rssFeedID, deleteOlder: false)
		_ = await database.updateAsync(parsedItems: [readLaterItem], feedID: readLaterFeedID, deleteOlder: false)
		_ = await database.updateAsync(parsedItems: [newsletterItem], feedID: newsletterFeedID, deleteOlder: false)

		_ = await database.markAsync(articleIDs: [rssReadItem.articleID, rssStarredItem.articleID, readLaterItem.articleID, newsletterItem.articleID], statusKey: .read, flag: true)
		_ = await database.markAsync(articleIDs: [rssStarredItem.articleID], statusKey: .starred, flag: true)

		// Advance referenceDate 45 days into the future: read RSS article expires under 30-day policy,
		// while unread RSS (forever), starred RSS, Read Later, and Newsletters must remain intact.
		let futureReference = Date().addingTimeInterval(TimeInterval(45 * 24 * 60 * 60))
		let policy = ArticleRetentionPolicy(unreadRetention: .forever, readRetention: .days30)

		let deletedIDs = await database.purgeExpiredArticlesAsync(policy: policy, referenceDate: futureReference)
		#expect(deletedIDs == Set([rssReadItem.articleID]))

		database.emptyCaches()
		let remainingRSS = await database.fetchArticlesAsync(feedID: rssFeedID)
		#expect(Set(remainingRSS.map(\.articleID)) == Set([rssUnreadItem.articleID, rssStarredItem.articleID]))

		let remainingReadLater = await database.fetchArticlesAsync(feedID: readLaterFeedID)
		#expect(Set(remainingReadLater.map(\.articleID)) == Set([readLaterItem.articleID]))

		let remainingNewsletters = await database.fetchArticlesAsync(feedID: newsletterFeedID)
		#expect(Set(remainingNewsletters.map(\.articleID)) == Set([newsletterItem.articleID]))
	}

	@Test func purgeExpiredArticlesCanAlsoExpireOldUnreadWhenConfigured() async {
		let database = ArticlesDatabase(databaseFilePath: ":memory:", accountID: "retention-unread-test", retentionStyle: .feedBased)
		let rssFeedID = "https://example.com/feed.xml"
		let unreadItem = makeParsedItem(feedURL: rssFeedID, uniqueID: "rss-unread-expiring")

		_ = await database.updateAsync(parsedItems: [unreadItem], feedID: rssFeedID, deleteOlder: false)

		let futureReference = Date().addingTimeInterval(TimeInterval(15 * 24 * 60 * 60))
		let policy = ArticleRetentionPolicy(unreadRetention: .days7, readRetention: .days30)

		let deletedIDs = await database.purgeExpiredArticlesAsync(policy: policy, referenceDate: futureReference)
		#expect(deletedIDs == Set([unreadItem.articleID]))

		database.emptyCaches()
		let remaining = await database.fetchArticlesAsync(feedID: rssFeedID)
		#expect(remaining.isEmpty)
	}

	@Test func syntheticFeedItemsOlderThanSixMonthsStayUnread() async {
		let database = ArticlesDatabase(databaseFilePath: ":memory:", accountID: "synthetic-age-test", retentionStyle: .feedBased)
		let rssFeedID = "https://example.com/feed.xml"
		let readLaterFeedID = SyntheticFeedIdentifier.defaultReadLaterFeedURL
		let twoYearsAgo = Date().addingTimeInterval(-TimeInterval(730 * 24 * 60 * 60))

		let oldRSSItem = makeParsedItem(feedURL: rssFeedID, uniqueID: "old-rss", datePublished: twoYearsAgo)
		let oldInboxItem = makeParsedItem(feedURL: readLaterFeedID, uniqueID: "old-inbox", datePublished: twoYearsAgo)

		_ = await database.updateAsync(parsedItems: [oldRSSItem], feedID: rssFeedID, deleteOlder: false)
		_ = await database.updateAsync(parsedItems: [oldInboxItem], feedID: readLaterFeedID, deleteOlder: false)

		let rssArticles = await database.fetchArticlesAsync(feedID: rssFeedID)
		let inboxArticles = await database.fetchArticlesAsync(feedID: readLaterFeedID)

		#expect(rssArticles.first?.status.read == true)
		#expect(inboxArticles.first?.status.read == false)
	}

	@Test func archivingInboxArticleRemovesItFromUnstarredUnreadCountWhilePreservingStorage() async {
		let database = ArticlesDatabase(databaseFilePath: ":memory:", accountID: "inbox-archive-test", retentionStyle: .feedBased)
		let readLaterFeedID = SyntheticFeedIdentifier.defaultReadLaterFeedURL

		let first = makeParsedItem(feedURL: readLaterFeedID, uniqueID: "inbox-1")
		let second = makeParsedItem(feedURL: readLaterFeedID, uniqueID: "inbox-2")

		_ = await database.updateAsync(parsedItems: [first, second], feedID: readLaterFeedID, deleteOlder: false)

		let initialInboxUnread = await database.fetchUnstarredUnreadCountAsync(feedIDs: [readLaterFeedID])
		#expect(initialInboxUnread == 2)

		// Archive `first` (mark starred): it stays persisted in Archive (starred) while dropping out of unstarred Inbox counts.
		_ = await database.markAsync(articleIDs: [first.articleID], statusKey: .starred, flag: true)

		let postArchiveInboxUnread = await database.fetchUnstarredUnreadCountAsync(feedIDs: [readLaterFeedID])
		#expect(postArchiveInboxUnread == 1)

		let starred = database.fetchStarredArticles(feedIDs: [readLaterFeedID])
		#expect(Set(starred.map(\.articleID)) == Set([first.articleID]))

		let inboxRemaining = await database.fetchArticlesAsync(feedID: readLaterFeedID).filter { !$0.status.starred }
		#expect(Set(inboxRemaining.map(\.articleID)) == Set([second.articleID]))
	}

	private func makeParsedItem(feedURL: String, uniqueID: String, datePublished: Date = Date()) -> ParsedItem {
		ParsedItem(
			syncServiceID: nil,
			uniqueID: uniqueID,
			feedURL: feedURL,
			url: "https://example.com/\(uniqueID)",
			externalURL: nil,
			title: "Article \(uniqueID)",
			language: nil,
			contentHTML: "<p>Body \(uniqueID)</p>",
			contentText: nil,
			markdown: nil,
			summary: nil,
			imageURL: nil,
			thumbnailURL: nil,
			bannerImageURL: nil,
			datePublished: datePublished,
			dateModified: nil,
			authors: nil,
			tags: nil,
			attachments: nil
		)
	}
}
