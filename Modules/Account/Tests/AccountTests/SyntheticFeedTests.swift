//
//  SyntheticFeedTests.swift
//  AccountTests
//

import Foundation
import XCTest
import Articles
import SyncDatabase
@testable import Account

final class SyntheticFeedTests: XCTestCase {

	func testSyntheticFeedIdentifierDetection() {
		XCTAssertTrue(SyntheticFeedIdentifier.isSyntheticFeedID("nnw-readlater://saved"))
		XCTAssertTrue(SyntheticFeedIdentifier.isReadLaterFeedID("nnw-readlater://saved"))
		XCTAssertFalse(SyntheticFeedIdentifier.isNewsletterFeedID("nnw-readlater://saved"))

		XCTAssertTrue(SyntheticFeedIdentifier.isSyntheticFeedID("nnw-newsletter://inbox"))
		XCTAssertTrue(SyntheticFeedIdentifier.isNewsletterFeedID("nnw-newsletter://inbox"))
		XCTAssertFalse(SyntheticFeedIdentifier.isReadLaterFeedID("nnw-newsletter://inbox"))

		XCTAssertTrue(SyntheticFeedIdentifier.isSyntheticFeedID("nnw-trash://deleted"))
		XCTAssertTrue(SyntheticFeedIdentifier.isTrashFeedID("nnw-trash://deleted"))
		XCTAssertFalse(SyntheticFeedIdentifier.isReadLaterFeedID("nnw-trash://deleted"))
		XCTAssertFalse(SyntheticFeedIdentifier.isNewsletterFeedID("nnw-trash://deleted"))

		XCTAssertFalse(SyntheticFeedIdentifier.isSyntheticFeedID("https://daringfireball.net/feeds/main"))
	}

	func testTrashUniqueIDRoundTripPreservesOriginalFeedAndPipes() {
		let originalFeed = SyntheticFeedIdentifier.defaultReadLaterFeedURL
		let originalUnique = "https://example.com/post?a=1|b=2"
		let encoded = SyntheticFeedIdentifier.makeTrashUniqueID(originalFeedID: originalFeed, originalUniqueID: originalUnique)

		let decoded = SyntheticFeedIdentifier.parseTrashUniqueID(encoded)
		XCTAssertEqual(decoded?.originalFeedID, originalFeed)
		XCTAssertEqual(decoded?.originalUniqueID, originalUnique)

		XCTAssertNil(SyntheticFeedIdentifier.parseTrashUniqueID("https://example.com/plain"))
	}

	func testArticleTrashEligibilityFlags() {
		let status = ArticleStatus(articleID: "t1", read: false, starred: false, dateArrived: Date())
		let readLater = Article(
			accountID: "acc", articleID: "t1", feedID: SyntheticFeedIdentifier.defaultReadLaterFeedURL,
			uniqueID: "u1", title: "Saved", contentHTML: "<p>Hi</p>", contentText: nil, markdown: nil,
			url: nil, externalURL: nil, summary: nil, imageURL: nil, thumbnailURL: nil,
			datePublished: nil, dateModified: nil, authors: nil, attachments: nil, status: status
		)
		let trashed = Article(
			accountID: "acc", articleID: "t2", feedID: SyntheticFeedIdentifier.defaultTrashFeedURL,
			uniqueID: SyntheticFeedIdentifier.makeTrashUniqueID(originalFeedID: SyntheticFeedIdentifier.defaultReadLaterFeedURL, originalUniqueID: "u1"),
			title: "Saved", contentHTML: "<p>Hi</p>", contentText: nil, markdown: nil,
			url: nil, externalURL: nil, summary: nil, imageURL: nil, thumbnailURL: nil,
			datePublished: nil, dateModified: Date(), authors: nil, attachments: nil, status: status
		)
		let regularRSS = Article(
			accountID: "acc", articleID: "t3", feedID: "https://example.com/feed.xml",
			uniqueID: "u3", title: "RSS", contentHTML: "<p>RSS</p>", contentText: nil, markdown: nil,
			url: nil, externalURL: nil, summary: nil, imageURL: nil, thumbnailURL: nil,
			datePublished: nil, dateModified: nil, authors: nil, attachments: nil, status: status
		)

		let newsletter = Article(
			accountID: "acc", articleID: "t4", feedID: SyntheticFeedIdentifier.defaultNewsletterFeedURL,
			uniqueID: "<msg-4@example.com>", title: "Newsletter", contentHTML: "<p>News</p>", contentText: nil, markdown: nil,
			url: nil, externalURL: nil, summary: nil, imageURL: nil, thumbnailURL: nil,
			datePublished: nil, dateModified: nil, authors: nil, attachments: nil, status: status
		)

		XCTAssertTrue(readLater.canMoveToTrash)
		XCTAssertFalse(readLater.isTrashedArticle)
		XCTAssertFalse(readLater.canAddToInbox)

		XCTAssertTrue(newsletter.canMoveToTrash)
		XCTAssertFalse(newsletter.isTrashedArticle)
		XCTAssertTrue(newsletter.canAddToInbox)

		XCTAssertFalse(trashed.canMoveToTrash)
		XCTAssertTrue(trashed.isTrashedArticle)
		XCTAssertFalse(trashed.canAddToInbox)

		XCTAssertFalse(regularRSS.canMoveToTrash)
		XCTAssertFalse(regularRSS.isTrashedArticle)
		XCTAssertTrue(regularRSS.canAddToInbox)

		// Trashed article still syncs full content across devices while in Trash,
		// and deletes cleanly from CloudKit when explicitly purged/deleted.
		let trashedReadUpdate = CloudKitArticleStatusUpdate(
			articleID: "t2",
			statuses: [SyncStatus(articleID: "t2", key: .read, flag: true)],
			article: trashed,
			syncArticleContentForUnreadArticles: { false }
		)
		XCTAssertEqual(trashedReadUpdate?.record, .all)

		let trashedPurgeUpdate = CloudKitArticleStatusUpdate(
			articleID: "t2",
			statuses: [SyncStatus(articleID: "t2", key: .deleted, flag: true)],
			article: trashed,
			syncArticleContentForUnreadArticles: { false }
		)
		XCTAssertEqual(trashedPurgeUpdate?.record, .delete)
	}

	func testCloudKitStatusUpdateKeepsSyntheticContentWhenRead() {
		let readStatus = ArticleStatus(articleID: "a1", read: true, starred: false, dateArrived: Date())
		let syntheticArticle = Article(
			accountID: "acc",
			articleID: "a1",
			feedID: SyntheticFeedIdentifier.defaultReadLaterFeedURL,
			uniqueID: "https://example.com/article",
			title: "Saved Article",
			contentHTML: "<p>Body</p>",
			contentText: nil,
			markdown: nil,
			url: "https://example.com/article",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			thumbnailURL: nil,
			datePublished: Date(),
			dateModified: nil,
			authors: nil,
			attachments: nil,
			status: readStatus
		)

		let statusUpdate = CloudKitArticleStatusUpdate(
			articleID: "a1",
			statuses: [SyncStatus(articleID: "a1", key: .read, flag: true)],
			article: syntheticArticle,
			syncArticleContentForUnreadArticles: { false }
		)

		XCTAssertNotNil(statusUpdate)
		XCTAssertEqual(statusUpdate?.record, .all)
	}

	func testCloudKitStatusUpdateDeletesSyntheticArticleOnlyOnExplicitDelete() {
		let readStatus = ArticleStatus(articleID: "a2", read: true, starred: false, dateArrived: Date())
		let newsletterArticle = Article(
			accountID: "acc",
			articleID: "a2",
			feedID: SyntheticFeedIdentifier.defaultNewsletterFeedURL,
			uniqueID: "<msg-123@example.com>",
			title: "Weekly Issue",
			contentHTML: "<p>Newsletter</p>",
			contentText: nil,
			markdown: nil,
			url: nil,
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			thumbnailURL: nil,
			datePublished: Date(),
			dateModified: nil,
			authors: nil,
			attachments: nil,
			status: readStatus
		)

		let deleteUpdate = CloudKitArticleStatusUpdate(
			articleID: "a2",
			statuses: [SyncStatus(articleID: "a2", key: .deleted, flag: true)],
			article: newsletterArticle,
			syncArticleContentForUnreadArticles: { false }
		)

		XCTAssertEqual(deleteUpdate?.record, .delete)
	}

	func testCloudKitAccountTypeIsNotDeveloperRestricted() {
		XCTAssertFalse(AccountType.cloudKit.isDeveloperRestricted)
	}
}
