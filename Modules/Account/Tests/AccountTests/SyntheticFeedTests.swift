//
//  SyntheticFeedTests.swift
//  AccountTests
//

import Foundation
import CloudKit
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

	func testCloudKitStatusUpdateAlwaysUploadsFullSyntheticRecordForNewAndUpdated() {
		let unreadStatus = ArticleStatus(articleID: "a3", read: false, starred: false, dateArrived: Date())
		let inboxArticle = Article(
			accountID: "acc",
			articleID: "a3",
			feedID: SyntheticFeedIdentifier.defaultReadLaterFeedURL,
			uniqueID: "https://example.com/inbox-item",
			title: "Inbox Item",
			contentHTML: "<p>Full body</p>",
			contentText: nil,
			markdown: nil,
			url: "https://example.com/inbox-item",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			thumbnailURL: nil,
			datePublished: Date(),
			dateModified: nil,
			authors: nil,
			attachments: nil,
			status: unreadStatus
		)

		let newUpdate = CloudKitArticleStatusUpdate(
			articleID: "a3",
			statuses: [SyncStatus(articleID: "a3", key: .new, flag: true)],
			article: inboxArticle,
			syncArticleContentForUnreadArticles: { false }
		)
		XCTAssertEqual(newUpdate?.record, .all)

		let updatedUpdate = CloudKitArticleStatusUpdate(
			articleID: "a3",
			statuses: [SyncStatus(articleID: "a3", key: .new, flag: false)],
			article: inboxArticle,
			syncArticleContentForUnreadArticles: { false }
		)
		XCTAssertEqual(updatedUpdate?.record, .all)

		let archivedInboxStatus = ArticleStatus(articleID: "a3", read: true, starred: true, dateArrived: Date())
		let archivedInboxArticle = Article(
			accountID: "acc",
			articleID: "a3",
			feedID: SyntheticFeedIdentifier.defaultReadLaterFeedURL,
			uniqueID: "https://example.com/inbox-item",
			title: "Inbox Item",
			contentHTML: "<p>Full body</p>",
			contentText: nil,
			markdown: nil,
			url: "https://example.com/inbox-item",
			externalURL: nil,
			summary: nil,
			imageURL: nil,
			thumbnailURL: nil,
			datePublished: Date(),
			dateModified: nil,
			authors: nil,
			attachments: nil,
			status: archivedInboxStatus
		)
		let archivedUpdate = CloudKitArticleStatusUpdate(
			articleID: "a3",
			statuses: [SyncStatus(articleID: "a3", key: .starred, flag: true)],
			article: archivedInboxArticle,
			syncArticleContentForUnreadArticles: { false }
		)
		XCTAssertEqual(archivedUpdate?.record, .all)
		XCTAssertTrue(archivedUpdate?.isStarred == true)
	}

	func testCloudKitAccountTypeIsNotDeveloperRestricted() {
		XCTAssertFalse(AccountType.cloudKit.isDeveloperRestricted)
	}

	@MainActor
	func testCloudKitInlineArticleRecordDoesNotPolluteChangedKeysWithOptionalFields() {
		let zoneID = CKRecordZone.ID(zoneName: "Articles", ownerName: CKCurrentUserDefaultName)
		let recordID = CKRecord.ID(recordName: "a|inbox-1", zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitArticlesZone.CloudKitArticle.recordType, recordID: recordID)
		record[CloudKitArticlesZone.CloudKitArticle.Fields.feedURL] = SyntheticFeedIdentifier.defaultReadLaterFeedURL
		record[CloudKitArticlesZone.CloudKitArticle.Fields.uniqueID] = "https://example.com/post"
		record[CloudKitArticlesZone.CloudKitArticle.Fields.title] = "Example Post"

		let html = "<article><h1>Example Post</h1><p>Hello world from iOS Share Sheet.</p></article>"
		let text = "Example Post\nHello world from iOS Share Sheet."
		let payload = CloudKitArticlesZone.PendingArticleRecord(
			record: record,
			contentHTML: html,
			contentText: text
		)

		let tempFiles = CloudKitArticlesZone.compressArticlePayloads([payload])
		defer { CloudKitArticlesZone.removeTempAssetFiles(tempFiles) }

		XCTAssertTrue(tempFiles.isEmpty)
		let changedKeys = Set(record.changedKeys())
		XCTAssertTrue(changedKeys.contains(CloudKitArticlesZone.CloudKitArticle.Fields.contentHTMLData))
		XCTAssertTrue(changedKeys.contains(CloudKitArticlesZone.CloudKitArticle.Fields.contentTextData))
		XCTAssertFalse(changedKeys.contains(CloudKitArticlesZone.CloudKitArticle.Fields.contentHTMLAsset))
		XCTAssertFalse(changedKeys.contains(CloudKitArticlesZone.CloudKitArticle.Fields.contentHTML))
		XCTAssertFalse(changedKeys.contains(CloudKitArticlesZone.CloudKitArticle.Fields.contentText))

		let parsed = makeParsedItem(record)
		XCTAssertEqual(parsed?.feedURL, SyntheticFeedIdentifier.defaultReadLaterFeedURL)
		XCTAssertEqual(parsed?.uniqueID, "https://example.com/post")
		XCTAssertEqual(parsed?.title, "Example Post")
		XCTAssertEqual(parsed?.contentHTML, html)
		XCTAssertEqual(parsed?.contentText, text)
	}

	@MainActor
	func testCloudKitInlineRecordDropsRedundantContentTextWhenOverCombinedBudget() {
		let zoneID = CKRecordZone.ID(zoneName: "Articles", ownerName: CKCurrentUserDefaultName)
		let recordID = CKRecord.ID(recordName: "a|inbox-big", zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitArticlesZone.CloudKitArticle.recordType, recordID: recordID)
		record[CloudKitArticlesZone.CloudKitArticle.Fields.feedURL] = SyntheticFeedIdentifier.defaultReadLaterFeedURL
		record[CloudKitArticlesZone.CloudKitArticle.Fields.uniqueID] = "https://example.com/big"

		// Generate incompressible pseudo-random ASCII strings so compressed HTML + compressed text > 850 KB
		// while compressed HTML alone stays under 700 KB.
		func makeRandomASCII(count: Int, seed: UInt64) -> String {
			var state = seed
			let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ")
			var chars = [Character]()
			chars.reserveCapacity(count)
			for _ in 0..<count {
				state = state &* 6364136223846793005 &+ 1442695040888963407
				chars.append(alphabet[Int((state >> 33) % UInt64(alphabet.count))])
			}
			return String(chars)
		}

		let html = "<p>" + makeRandomASCII(count: 750_000, seed: 1) + "</p>"
		let text = makeRandomASCII(count: 500_000, seed: 2)
		let payload = CloudKitArticlesZone.PendingArticleRecord(
			record: record,
			contentHTML: html,
			contentText: text
		)

		let tempFiles = CloudKitArticlesZone.compressArticlePayloads([payload])
		defer { CloudKitArticlesZone.removeTempAssetFiles(tempFiles) }

		XCTAssertTrue(tempFiles.isEmpty)
		XCTAssertNotNil(record[CloudKitArticlesZone.CloudKitArticle.Fields.contentHTMLData])
		XCTAssertNil(record[CloudKitArticlesZone.CloudKitArticle.Fields.contentTextData])
		XCTAssertFalse(Set(record.changedKeys()).contains(CloudKitArticlesZone.CloudKitArticle.Fields.contentHTMLAsset))
	}
}
