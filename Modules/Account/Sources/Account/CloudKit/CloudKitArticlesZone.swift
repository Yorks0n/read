//
//  CloudKitArticlesZone.swift
//  Account
//
//  Created by Maurice Parker on 4/1/20.
//  Copyright © 2020 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSParser
import CloudKit
import Articles
import ArticlesDatabase
import ActivityLog
import SyncDatabase
import CloudKitSync

final class CloudKitArticlesZone: CloudKitZone {

	private static let logger = cloudKitLogger
	private static let staleStatusRecordInterval: TimeInterval = ArticleStatus.staleIntervalInSeconds
	private static let cleanUpLimit = 400
	private static let jsonEncoder = JSONEncoder()
	private static let matchAllPredicate = NSPredicate(format: "creationDate >= %@", Date.distantPast as CVarArg)

	struct StatusRecordInfo {
		let read: Bool
		let starred: Bool
		let creationDate: Date?
		let feedExternalID: String?

		init(record: CKRecord) {
			let readValue = record[CloudKitArticleStatus.Fields.read] as? String ?? "1"
			let starredValue = record[CloudKitArticleStatus.Fields.starred] as? String ?? "0"
			self.read = readValue != "0"
			self.starred = starredValue == "1"
			self.creationDate = record.creationDate
			self.feedExternalID = record[CloudKitArticleStatus.Fields.feedExternalID] as? String
		}
	}

	struct StatusRecordScanResult {
		let total: Int
		let starred: Int
		let unread: Int
		let read: Int
		let stale: Int
		let statusByRecordID: [CKRecord.ID: StatusRecordInfo]
	}

	struct ArticleRecordScanResult {
		let total: Int
		let starred: Int
		let unread: Int
		let read: Int
		let orphaned: Int
		let contentRecordIDByStatusID: [CKRecord.ID: CKRecord.ID]
		let orphanedContentRecordIDs: [CKRecord.ID]
	}

	struct ScanCache {
		private static let maxAge: TimeInterval = 5 * 60

		let creationDate: Date
		let statusByRecordID: [CKRecord.ID: StatusRecordInfo]
		let contentRecordIDByStatusID: [CKRecord.ID: CKRecord.ID]
		let orphanedContentRecordIDs: [CKRecord.ID]

		var isValid: Bool {
			Date().timeIntervalSince(creationDate) < Self.maxAge
		}
	}

	var zoneID: CKRecordZone.ID

	weak var container: CKContainer?
	weak var database: CKDatabase?
	var delegate: CloudKitZoneDelegate?
	var fetchChangesPageHandler: CloudKitZoneFetchPageHandler?

	private var scanCache: ScanCache?

	struct CloudKitArticle: Sendable {
		static let recordType = "Article"
		struct Fields {
			static let articleStatus = "articleStatus"
			static let feedURL = "webFeedURL"
			static let uniqueID = "uniqueID"
			static let title = "title"
			static let contentHTML = "contentHTML"
			static let contentHTMLData = "contentHTMLData"
			static let contentHTMLAsset = "contentHTMLAsset"
			static let contentText = "contentText"
			static let contentTextData = "contentTextData"
			static let url = "url"
			static let externalURL = "externalURL"
			static let summary = "summary"
			static let imageURL = "imageURL"
			static let datePublished = "datePublished"
			static let dateModified = "dateModified"
			static let parsedAuthors = "parsedAuthors"
		}
	}

	nonisolated static let maxInlineCompressedHTMLBytes = 700_000
	nonisolated static let maxInlineCombinedCompressedBytes = 850_000

	struct CloudKitArticleStatus: Sendable {
		static let recordType = "ArticleStatus"
		struct Fields {
			static let feedExternalID = "webFeedExternalID"
			static let read = "read"
			static let starred = "starred"
		}
	}

	let syncArticleContentForUnreadArticles: @Sendable () -> Bool

	init(container: CKContainer, syncArticleContentForUnreadArticles: @escaping @Sendable () -> Bool) {
		self.container = container
		self.database = container.privateCloudDatabase
		self.zoneID = CKRecordZone.ID(zoneName: "Articles", ownerName: CKCurrentUserDefaultName)
		self.syncArticleContentForUnreadArticles = syncArticleContentForUnreadArticles
	}

	/// Fetches article-status changes for the zone and returns the cumulative
	/// changed/deleted record counts across every page of the fetch.
	@discardableResult
	@MainActor func refreshArticles() async throws -> (changed: Int, deleted: Int) {
		let articlesDelegate = self.delegate as? CloudKitArticlesZoneDelegate
		articlesDelegate?.resetAccumulation()
		do {
			try await fetchChangesInZone()
		} catch {
			if case CloudKitZoneError.userDeletedZone = error {
				try await createZoneRecord()
				return try await refreshArticles()
			}
			throw error
		}
		return (
			changed: articlesDelegate?.accumulatedChangedCount ?? 0,
			deleted: articlesDelegate?.accumulatedDeletedCount ?? 0
		)
	}

	@MainActor func saveNewArticles(_ articles: Set<Article>) async throws {
		guard !articles.isEmpty else {
			return
		}

		var statusRecords = [CKRecord]()
		var articlePayloads = [PendingArticleRecord]()

		let syncUnreadContent = syncArticleContentForUnreadArticles()
		Self.logger.info("CloudKitArticlesZone: saveNewArticles syncUnreadContent: \(syncUnreadContent, privacy: .public)")

		for article in articles {
			if article.isSyntheticContent || article.status.starred {
				statusRecords.append(makeStatusRecord(article))
				articlePayloads.append(makeArticleRecord(article))
			} else if !article.status.read {
				statusRecords.append(makeStatusRecord(article))
				if syncUnreadContent {
					articlePayloads.append(makeArticleRecord(article))
				} else {
					Self.logger.debug("CloudKitArticlesZone: saveNewArticles skipping content for unread article \(article.articleID, privacy: .public)")
				}
			}
		}

		let tempFileURLs = await Task.detached(priority: .userInitiated) {
			Self.compressArticlePayloads(articlePayloads)
		}.value
		defer {
			Self.removeTempAssetFiles(tempFileURLs)
		}
		let records = statusRecords + articlePayloads.map(\.record)
		try await save(records)
	}

	func deleteArticles(_ feedExternalID: String, owner: ActivityOwner) async throws {
		let predicate = NSPredicate(format: "webFeedExternalID = %@", feedExternalID)
		let ckQuery = CKQuery(recordType: CloudKitArticleStatus.recordType, predicate: predicate)
		try await delete(ckQuery: ckQuery) { pageRecords in
			logCloudKitSubActivity(owner: owner, kind: .removeFeed, message: "\(pageRecords.count) records")
		}
	}

	/// Returns the count of articles whose content (not just status) was uploaded.
	@MainActor func modifyArticles(_ statusUpdates: [CloudKitArticleStatusUpdate]) async throws -> Int {
		guard !statusUpdates.isEmpty else {
			return 0
		}

		var statusRecords = [CKRecord]()
		var articlePayloads = [PendingArticleRecord]()
		var newStatusRecords = [CKRecord]()
		var newArticlePayloads = [PendingArticleRecord]()
		var deleteRecordIDs = [CKRecord.ID]()
		var contentUploadCount = 0

		let syncUnreadContent = syncArticleContentForUnreadArticles()
		Self.logger.info("CloudKitArticlesZone: modifyArticles syncUnreadContent: \(syncUnreadContent, privacy: .public)")

		for statusUpdate in statusUpdates {
			switch statusUpdate.record {
			case .all:
				statusRecords.append(self.makeStatusRecord(statusUpdate))
				articlePayloads.append(self.makeArticleRecord(statusUpdate.article!))
			case .new:
				newStatusRecords.append(self.makeStatusRecord(statusUpdate))
				if let article = statusUpdate.article, article.isSyntheticContent || article.status.starred || syncUnreadContent {
					newArticlePayloads.append(self.makeArticleRecord(article))
					contentUploadCount += 1
				} else {
					Self.logger.debug("CloudKitArticlesZone: modifyArticles skipping content for unread article \(statusUpdate.articleID, privacy: .public)")
				}
			case .delete:
				deleteRecordIDs.append(CKRecord.ID(recordName: self.statusID(statusUpdate.articleID), zoneID: zoneID))
				deleteRecordIDs.append(CKRecord.ID(recordName: self.articleID(statusUpdate.articleID), zoneID: zoneID))
			case .statusOnly:
				statusRecords.append(self.makeStatusRecord(statusUpdate))
				deleteRecordIDs.append(CKRecord.ID(recordName: self.articleID(statusUpdate.articleID), zoneID: zoneID))
			}
		}

		let tempFileURLs = await Task.detached(priority: .userInitiated) {
			Self.compressArticlePayloads(articlePayloads) + Self.compressArticlePayloads(newArticlePayloads)
		}.value
		defer {
			Self.removeTempAssetFiles(tempFileURLs)
		}

		let newRecords = newStatusRecords + newArticlePayloads.map(\.record)
		let articleRecords = articlePayloads.map(\.record)

		// Statuses go first, and on their own. They're what sync correctness depends on, and
		// `modify` is atomic, so batching them with content records means one article too big
		// to store rejects every status in the request. Sending them first is also the right
		// order: an article record references its status record.
		do {
			try await modify(recordsToSave: statusRecords, recordIDsToDelete: deleteRecordIDs)
			try await saveIfNew(newRecords)
		} catch {
			try await handleModifyArticlesError(error, statusUpdates: statusUpdates)
			return contentUploadCount
		}

		// Content is an optimization for regular RSS articles, so a failure leaves the statuses sent.
		// Synthetic articles (Inbox / Newsletters / Trash) have no remote RSS feed to re-fetch from,
		// so propagate errors when any synthetic content record fails to upload so it will be retried.
		if !articleRecords.isEmpty {
			do {
				try await modify(recordsToSave: articleRecords, recordIDsToDelete: [])
				contentUploadCount += articleRecords.count
			} catch {
				Self.logger.error("CloudKitArticlesZone: modifyArticles content upload failed: \(error.localizedDescription)")
				let hasSyntheticContent = articleRecords.contains { record in
					guard let feedURL = record[CloudKitArticle.Fields.feedURL] as? String else {
						return false
					}
					return SyntheticFeedIdentifier.isSyntheticFeedID(feedURL)
				}
				if hasSyntheticContent {
					throw error
				}
			}
		}

		return contentUploadCount
	}

	/// Periodic cleanup path. Scans content records incrementally, stopping when
	/// the limit is hit. No `ScanCache` awareness — the periodic cleanup runs on
	/// launch before the user would open the stats window.
	func cleanUpRecords(account: Account, syncUnreadContent: Bool, deleteStaleRecords: Bool, limit: Int = CloudKitArticlesZone.cleanUpLimit) async throws -> Int {
		guard let database else {
			return 0
		}

		let owner = account.activityOwner
		let protectedFeedExternalIDs = syntheticFeedExternalIDs(for: account)

		Self.logger.info("CloudKitArticlesZone: cleanUpRecords: performing incremental scan")
		let statusByRecordID = try await fetchStatusRecordMap(owner: owner)

		var deleteRecordIDs = try await scanContentRecordsIncrementally(owner: owner, database: database, statusByRecordID: statusByRecordID, protectedFeedExternalIDs: protectedFeedExternalIDs, syncUnreadContent: syncUnreadContent, limit: limit)
		Self.logger.info("CloudKitArticlesZone: cleanUpRecords: \(deleteRecordIDs.count, privacy: .public) content records to delete")

		if deleteStaleRecords && deleteRecordIDs.count < limit {
			let statusIDs = staleStatusRecordIDsToDelete(from: statusByRecordID, protectedFeedExternalIDs: protectedFeedExternalIDs, limit: limit - deleteRecordIDs.count)
			Self.logger.info("CloudKitArticlesZone: cleanUpRecords: \(statusIDs.count, privacy: .public) status records to delete")
			deleteRecordIDs.append(contentsOf: statusIDs)
		}

		return try await deleteCleanUpRecords(deleteRecordIDs, account: account)
	}

	/// Cache-aware cleanup with per-category progress reporting.
	/// Deletes records in separate batches by category so the caller
	/// can update progress after each category completes.
	func cleanUpRecordsUsingCache(account: Account, syncUnreadContent: Bool, deleteStaleRecords: Bool, progress: @escaping @MainActor @Sendable (CloudKitCleanUpProgress) -> Void) async throws {
		guard database != nil else {
			return
		}

		let owner = account.activityOwner
		let protectedFeedExternalIDs = syntheticFeedExternalIDs(for: account)

		let statusByRecordID: [CKRecord.ID: StatusRecordInfo]
		let contentRecordIDByStatusID: [CKRecord.ID: CKRecord.ID]
		let orphanedContentRecordIDs: [CKRecord.ID]

		if let cache = scanCache, cache.isValid {
			Self.logger.info("CloudKitArticlesZone: cleanUpRecordsUsingCache(progress:): using cached scan data")
			statusByRecordID = cache.statusByRecordID
			contentRecordIDByStatusID = cache.contentRecordIDByStatusID
			orphanedContentRecordIDs = cache.orphanedContentRecordIDs
		} else {
			Self.logger.info("CloudKitArticlesZone: cleanUpRecordsUsingCache(progress:): no valid cache, performing full scan")
			statusByRecordID = try await fetchStatusRecordMap(owner: owner)
			let mappings = try await fetchAllContentRecordMappings(owner: owner)
			contentRecordIDByStatusID = mappings.contentRecordIDByStatusID
			orphanedContentRecordIDs = mappings.orphanedContentRecordIDs
		}
		scanCache = nil

		// Categorize content record IDs
		let categorized = categorizeContentRecordIDs(contentRecordIDByStatusID: contentRecordIDByStatusID, orphanedContentRecordIDs: orphanedContentRecordIDs, statusByRecordID: statusByRecordID, protectedFeedExternalIDs: protectedFeedExternalIDs, syncUnreadContent: syncUnreadContent)

		let staleStatusIDs = staleStatusRecordIDsToDelete(from: statusByRecordID, protectedFeedExternalIDs: protectedFeedExternalIDs)

		var staleStatusDeleted = 0
		var readContentDeleted = 0
		var unreadContentDeleted = 0

		func reportProgress(_ phase: CloudKitCleanUpPhase) {
			progress(CloudKitCleanUpProgress(phase: phase, staleStatusDeleted: staleStatusDeleted, readContentDeleted: readContentDeleted, unreadContentDeleted: unreadContentDeleted))
		}

		// Delete stale status records
		if deleteStaleRecords && !staleStatusIDs.isEmpty {
			reportProgress(.deletingStaleStatus)
			Self.logger.info("CloudKitArticlesZone: cleanUpRecordsUsingCache(progress:): deleting \(staleStatusIDs.count, privacy: .public) stale status records")
			for batch in staleStatusIDs.chunked(into: Self.cleanUpLimit) {
				try await account.logActivity(kind: .cleanUpCloudKitRecords, detail: ActivityLog.shared.nextTaskNumberString(), successMessage: { _ in "\(batch.count) stale status records" }, {
					try await delete(recordIDs: batch)
				})
				staleStatusDeleted += batch.count
				reportProgress(.deletingStaleStatus)
			}
		}

		// Delete read content records
		if !categorized.readContentIDs.isEmpty {
			reportProgress(.deletingReadContent)
			Self.logger.info("CloudKitArticlesZone: cleanUpRecordsUsingCache(progress:): deleting \(categorized.readContentIDs.count, privacy: .public) read content records")
			for batch in categorized.readContentIDs.chunked(into: Self.cleanUpLimit) {
				try await account.logActivity(kind: .cleanUpCloudKitRecords, detail: ActivityLog.shared.nextTaskNumberString(), successMessage: { _ in "\(batch.count) read content records" }, {
					try await delete(recordIDs: batch)
				})
				readContentDeleted += batch.count
				reportProgress(.deletingReadContent)
			}
		}

		// Delete unread content records
		if !categorized.unreadContentIDs.isEmpty {
			reportProgress(.deletingUnreadContent)
			Self.logger.info("CloudKitArticlesZone: cleanUpRecordsUsingCache(progress:): deleting \(categorized.unreadContentIDs.count, privacy: .public) unread content records")
			for batch in categorized.unreadContentIDs.chunked(into: Self.cleanUpLimit) {
				try await account.logActivity(kind: .cleanUpCloudKitRecords, detail: ActivityLog.shared.nextTaskNumberString(), successMessage: { _ in "\(batch.count) unread content records" }, {
					try await delete(recordIDs: batch)
				})
				unreadContentDeleted += batch.count
				reportProgress(.deletingUnreadContent)
			}
		}

		reportProgress(.completed)
		Self.logger.info("CloudKitArticlesZone: cleanUpRecordsUsingCache(progress:): completed — stale: \(staleStatusDeleted, privacy: .public), read: \(readContentDeleted, privacy: .public), unread: \(unreadContentDeleted, privacy: .public)")
	}

	func fetchStats(account: Account, progress: @escaping CloudKitStatsProgressHandler) async throws -> CloudKitStats {

		func makeStats(_ statusScan: StatusRecordScanResult? = nil, _ articleScan: ArticleRecordScanResult? = nil) -> CloudKitStats {
			CloudKitStats(
				statusCount: statusScan?.total ?? 0,
				starredStatusCount: statusScan?.starred ?? 0,
				unreadStatusCount: statusScan?.unread ?? 0,
				readStatusCount: statusScan?.read ?? 0,
				staleStatusCount: statusScan?.stale ?? 0,
				articleCount: articleScan?.total ?? 0,
				starredArticleCount: articleScan?.starred ?? 0,
				unreadArticleCount: articleScan?.unread ?? 0,
				readArticleCount: (articleScan?.read ?? 0) + (articleScan?.orphaned ?? 0)
			)
		}

		let owner = account.activityOwner

		// Phase 1: Scan all status records

		progress(makeStats())
		let statusScan = try await account.logActivity(
			kind: .scanCloudKitStatusRecords,
			successMessage: { "\($0.total) status records — \($0.unread) unread, \($0.starred) starred, \($0.stale) stale" },
			{
				try await scanStatusRecords(owner: owner) { statusResult in
					progress(makeStats(statusResult))
				}
			}
		)

		// Phase 2: Scan all article content records

		try Task.checkCancellation()
		progress(makeStats(statusScan))

		let contentScan = try await account.logActivity(
			kind: .scanCloudKitArticleRecords,
			successMessage: { "\($0.total) article records — \($0.orphaned) orphaned" },
			{
				try await scanArticleContentRecords(owner: owner, statusByRecordID: statusScan.statusByRecordID) { articleResult in
					progress(makeStats(statusScan, articleResult))
				}
			}
		)

		scanCache = ScanCache(
			creationDate: Date(),
			statusByRecordID: statusScan.statusByRecordID,
			contentRecordIDByStatusID: contentScan.contentRecordIDByStatusID,
			orphanedContentRecordIDs: contentScan.orphanedContentRecordIDs
		)

		return makeStats(statusScan, contentScan)
	}
}

private extension CloudKitArticlesZone {

	// MARK: - Record Cleanup Helpers

	@MainActor func syntheticFeedExternalIDs(for account: Account) -> Set<String> {
		Set(account.flattenedFeeds().filter(\.isSynthetic).compactMap(\.externalID))
	}

	/// Whether a content record should be deleted given its status.
	/// Orphaned records (nil status) are always deleted. Starred content
	/// and synthetic (Read Later / Newsletter) content are always kept.
	/// Read content and unread content (when syncing is off) are deleted.
	func shouldDeleteContentRecord(statusInfo: StatusRecordInfo?, protectedFeedExternalIDs: Set<String> = [], syncUnreadContent: Bool) -> Bool {
		guard let statusInfo else {
			return true
		}
		if let feedExternalID = statusInfo.feedExternalID, protectedFeedExternalIDs.contains(feedExternalID) {
			return false
		}
		if statusInfo.starred {
			return false
		}
		return statusInfo.read || !syncUnreadContent
	}

	/// Returns stale status record IDs from pre-fetched scan data: unstarred and non-synthetic.
	/// Respects `ArticleRetentionPolicy`: never deletes unread status records when unread retention is Forever.
	func staleStatusRecordIDsToDelete(from statusByRecordID: [CKRecord.ID: StatusRecordInfo], protectedFeedExternalIDs: Set<String> = [], limit: Int = .max) -> [CKRecord.ID] {
		let policy = ArticleRetentionPolicy.current
		let readStaleDays = max(policy.readRetention.isForever ? 180 : policy.readRetention.rawValue, 90)
		let readCutoffDate = Date(timeIntervalSinceNow: -TimeInterval(readStaleDays) * 24 * 60 * 60)
		let unreadCutoffDate: Date? = policy.unreadRetention.isForever
			? nil
			: Date(timeIntervalSinceNow: -TimeInterval(max(policy.unreadRetention.rawValue, 180)) * 24 * 60 * 60)

		var deleteRecordIDs = [CKRecord.ID]()
		for (recordID, statusInfo) in statusByRecordID {
			if deleteRecordIDs.count >= limit {
				break
			}
			if let feedExternalID = statusInfo.feedExternalID, protectedFeedExternalIDs.contains(feedExternalID) {
				continue
			}
			guard !statusInfo.starred, let creationDate = statusInfo.creationDate else {
				continue
			}
			if statusInfo.read {
				if creationDate < readCutoffDate {
					deleteRecordIDs.append(recordID)
				}
			} else if let unreadCutoffDate, creationDate < unreadCutoffDate {
				deleteRecordIDs.append(recordID)
			}
		}

		return deleteRecordIDs
	}

	struct CategorizedContentRecordIDs {
		let readContentIDs: [CKRecord.ID]
		let unreadContentIDs: [CKRecord.ID]
	}

	/// Categorizes content record IDs into read and unread buckets.
	/// Content records whose status record is missing (orphaned) are
	/// folded into read, since they are always cleaned up.
	/// Uses `shouldDeleteContentRecord` for the keep/delete decision.
	func categorizeContentRecordIDs(contentRecordIDByStatusID: [CKRecord.ID: CKRecord.ID], orphanedContentRecordIDs: [CKRecord.ID], statusByRecordID: [CKRecord.ID: StatusRecordInfo], protectedFeedExternalIDs: Set<String> = [], syncUnreadContent: Bool) -> CategorizedContentRecordIDs {
		var readContentIDs = [CKRecord.ID]()
		var unreadContentIDs = [CKRecord.ID]()

		// Orphaned content records are always cleaned up — fold into read.
		readContentIDs.append(contentsOf: orphanedContentRecordIDs)

		for (statusID, contentRecordID) in contentRecordIDByStatusID {
			let statusInfo = statusByRecordID[statusID]
			guard shouldDeleteContentRecord(statusInfo: statusInfo, protectedFeedExternalIDs: protectedFeedExternalIDs, syncUnreadContent: syncUnreadContent) else {
				continue
			}
			guard let statusInfo else {
				readContentIDs.append(contentRecordID)
				continue
			}
			if statusInfo.read {
				readContentIDs.append(contentRecordID)
			} else {
				unreadContentIDs.append(contentRecordID)
			}
		}

		return CategorizedContentRecordIDs(readContentIDs: readContentIDs, unreadContentIDs: unreadContentIDs)
	}

	// MARK: - Fresh Scan Helpers

	/// Fetches all status records and builds a map of record ID to status info.
	/// Used by cleanup when no cached scan data is available.
	func fetchStatusRecordMap(owner: ActivityOwner) async throws -> [CKRecord.ID: StatusRecordInfo] {
		Self.logger.info("CloudKitArticlesZone: fetchStatusRecordMap: querying all ArticleStatus records")
		let predicate = Self.matchAllPredicate
		let desiredKeys = [CloudKitArticleStatus.Fields.read, CloudKitArticleStatus.Fields.starred, CloudKitArticleStatus.Fields.feedExternalID]
		let ckQuery = CKQuery(recordType: CloudKitArticleStatus.recordType, predicate: predicate)

		var statusByRecordID = [CKRecord.ID: StatusRecordInfo]()
		try await queryPaginated(ckQuery, desiredKeys: desiredKeys) { pageRecords in
			for record in pageRecords {
				statusByRecordID[record.recordID] = StatusRecordInfo(record: record)
			}
			logCloudKitSubActivity(owner: owner, kind: .cleanUpCloudKitRecords, message: "\(pageRecords.count) status records")
		}
		Self.logger.info("CloudKitArticlesZone: fetchStatusRecordMap: fetched \(statusByRecordID.count, privacy: .public) records")
		return statusByRecordID
	}

	/// Fetches all article content records and builds a mapping of status record IDs
	/// to content record IDs, plus a list of orphaned content record IDs.
	/// Used by the unlimited cache-miss path in cleanUpRecordsUsingCache.
	func fetchAllContentRecordMappings(owner: ActivityOwner) async throws -> (contentRecordIDByStatusID: [CKRecord.ID: CKRecord.ID], orphanedContentRecordIDs: [CKRecord.ID]) {
		Self.logger.info("CloudKitArticlesZone: fetchAllContentRecordMappings: querying all Article records")
		let predicate = Self.matchAllPredicate
		let ckQuery = CKQuery(recordType: CloudKitArticle.recordType, predicate: predicate)

		var contentRecordIDByStatusID = [CKRecord.ID: CKRecord.ID]()
		var orphanedContentRecordIDs = [CKRecord.ID]()
		try await queryPaginated(ckQuery, desiredKeys: [CloudKitArticle.Fields.articleStatus, CloudKitArticle.Fields.feedURL]) { pageRecords in
			for record in pageRecords {
				if let feedURL = record[CloudKitArticle.Fields.feedURL] as? String, SyntheticFeedIdentifier.isSyntheticFeedID(feedURL) {
					continue
				}
				guard let reference = record[CloudKitArticle.Fields.articleStatus] as? CKRecord.Reference else {
					orphanedContentRecordIDs.append(record.recordID)
					continue
				}
				contentRecordIDByStatusID[reference.recordID] = record.recordID
			}
			logCloudKitSubActivity(owner: owner, kind: .cleanUpCloudKitRecords, message: "\(pageRecords.count) article records")
		}
		Self.logger.info("CloudKitArticlesZone: fetchAllContentRecordMappings: fetched \(contentRecordIDByStatusID.count + orphanedContentRecordIDs.count, privacy: .public) records")
		return (contentRecordIDByStatusID, orphanedContentRecordIDs)
	}

	/// Scans content records incrementally, stopping when the limit is hit.
	/// Uses the modern async CKDatabase pagination API directly.
	func scanContentRecordsIncrementally(owner: ActivityOwner, database: CKDatabase, statusByRecordID: [CKRecord.ID: StatusRecordInfo], protectedFeedExternalIDs: Set<String>, syncUnreadContent: Bool, limit: Int) async throws -> [CKRecord.ID] {
		Self.logger.info("CloudKitArticlesZone: scanContentRecordsIncrementally: querying Article records")
		let predicate = Self.matchAllPredicate
		let ckQuery = CKQuery(recordType: CloudKitArticle.recordType, predicate: predicate)

		var deleteRecordIDs = [CKRecord.ID]()

		var (matchResults, cursor) = try await logCloudKitSubActivity(owner: owner, kind: .cleanUpCloudKitRecords, message: { "\($0.matchResults.count) records" }, {
			try await database.records(
				matching: ckQuery, inZoneWith: zoneID,
				desiredKeys: [CloudKitArticle.Fields.articleStatus, CloudKitArticle.Fields.feedURL], resultsLimit: CKQueryOperation.maximumResults
			)
		})
		processMatchResults(matchResults, statusByRecordID: statusByRecordID, protectedFeedExternalIDs: protectedFeedExternalIDs, syncUnreadContent: syncUnreadContent, limit: limit, into: &deleteRecordIDs)

		while let nextCursor = cursor, deleteRecordIDs.count < limit {
			(matchResults, cursor) = try await logCloudKitSubActivity(owner: owner, kind: .cleanUpCloudKitRecords, message: { "\($0.matchResults.count) records" }, {
				try await database.records(
					continuingMatchFrom: nextCursor,
					desiredKeys: [CloudKitArticle.Fields.articleStatus, CloudKitArticle.Fields.feedURL], resultsLimit: CKQueryOperation.maximumResults
				)
			})
			processMatchResults(matchResults, statusByRecordID: statusByRecordID, protectedFeedExternalIDs: protectedFeedExternalIDs, syncUnreadContent: syncUnreadContent, limit: limit, into: &deleteRecordIDs)
		}

		Self.logger.info("CloudKitArticlesZone: scanContentRecordsIncrementally: found \(deleteRecordIDs.count, privacy: .public) records to delete")
		return deleteRecordIDs
	}

	/// Processes a page of match results from incremental content scanning,
	/// appending deletable record IDs to the output array.
	func processMatchResults(_ matchResults: [(CKRecord.ID, Result<CKRecord, Error>)], statusByRecordID: [CKRecord.ID: StatusRecordInfo], protectedFeedExternalIDs: Set<String>, syncUnreadContent: Bool, limit: Int, into deleteRecordIDs: inout [CKRecord.ID]) {
		for (_, result) in matchResults {
			if deleteRecordIDs.count >= limit {
				break
			}
			guard case .success(let record) = result else {
				continue
			}
			if let feedURL = record[CloudKitArticle.Fields.feedURL] as? String, SyntheticFeedIdentifier.isSyntheticFeedID(feedURL) {
				continue
			}
			let reference = record[CloudKitArticle.Fields.articleStatus] as? CKRecord.Reference
			let statusInfo = reference.flatMap { statusByRecordID[$0.recordID] }
			if shouldDeleteContentRecord(statusInfo: statusInfo, protectedFeedExternalIDs: protectedFeedExternalIDs, syncUnreadContent: syncUnreadContent) {
				deleteRecordIDs.append(record.recordID)
			}
		}
	}

	/// Shared tail for both cleanup entry points: log, delete.
	func deleteCleanUpRecords(_ deleteRecordIDs: [CKRecord.ID], account: Account) async throws -> Int {
		if deleteRecordIDs.isEmpty {
			Self.logger.info("CloudKitArticlesZone: cleanUpRecords: nothing to clean up")
			return 0
		}

		Self.logger.info("CloudKitArticlesZone: cleanUpRecords: deleting \(deleteRecordIDs.count, privacy: .public) total records")
		for batch in deleteRecordIDs.chunked(into: Self.cleanUpLimit) {
			try await account.logActivity(kind: .cleanUpCloudKitRecords, detail: ActivityLog.shared.nextTaskNumberString(), successMessage: { _ in "\(batch.count) records" }, {
				try await delete(recordIDs: batch)
			})
		}
		Self.logger.info("CloudKitArticlesZone: cleanUpRecords: deleted \(deleteRecordIDs.count, privacy: .public) records")
		return deleteRecordIDs.count
	}

	// MARK: - Stats Scanning

	func scanStatusRecords(owner: ActivityOwner, progress: @escaping @MainActor @Sendable (StatusRecordScanResult) async -> Void) async throws -> StatusRecordScanResult {

		let cutoffDate = Date(timeIntervalSinceNow: -Self.staleStatusRecordInterval)

		Self.logger.info("CloudKitArticlesZone: scanStatusRecords: querying all ArticleStatus records")
		let predicate = Self.matchAllPredicate
		let desiredKeys = [CloudKitArticleStatus.Fields.read, CloudKitArticleStatus.Fields.starred, CloudKitArticleStatus.Fields.feedExternalID]
		let ckQuery = CKQuery(recordType: CloudKitArticleStatus.recordType, predicate: predicate)

		var totalCount = 0
		var starredCount = 0
		var unreadCount = 0
		var readCount = 0
		var staleCount = 0
		var pagesCompleted = 0
		var statusByRecordID = [CKRecord.ID: StatusRecordInfo]()

		try await queryPaginated(ckQuery, desiredKeys: desiredKeys) { pageRecords in
			try Task.checkCancellation()
			for record in pageRecords {
				let statusInfo = StatusRecordInfo(record: record)
				statusByRecordID[record.recordID] = statusInfo

				if statusInfo.starred {
					starredCount += 1
				} else if statusInfo.read {
					readCount += 1
				} else {
					unreadCount += 1
				}

				if !statusInfo.starred, let creationDate = statusInfo.creationDate, creationDate < cutoffDate {
					staleCount += 1
				}
			}
			totalCount += pageRecords.count
			pagesCompleted += 1
			logCloudKitSubActivity(owner: owner, kind: .scanCloudKitStatusRecords, message: "\(pageRecords.count) records")
			await progress(StatusRecordScanResult(total: totalCount, starred: starredCount, unread: unreadCount, read: readCount, stale: staleCount, statusByRecordID: [:]))
		}

		Self.logger.info("CloudKitArticlesZone: scanStatusRecords: fetched \(totalCount, privacy: .public) ArticleStatus records in \(pagesCompleted, privacy: .public) pages — starred: \(starredCount, privacy: .public), unread: \(unreadCount, privacy: .public), read: \(readCount, privacy: .public), stale: \(staleCount, privacy: .public)")
		return StatusRecordScanResult(total: totalCount, starred: starredCount, unread: unreadCount, read: readCount, stale: staleCount, statusByRecordID: statusByRecordID)
	}

	func scanArticleContentRecords(owner: ActivityOwner, statusByRecordID: [CKRecord.ID: StatusRecordInfo], progress: @escaping @MainActor @Sendable (ArticleRecordScanResult) async -> Void) async throws -> ArticleRecordScanResult {
		guard database != nil else {
			Self.logger.info("CloudKitArticlesZone: scanArticleContentRecords: no database, returning 0")
			return ArticleRecordScanResult(total: 0, starred: 0, unread: 0, read: 0, orphaned: 0, contentRecordIDByStatusID: [:], orphanedContentRecordIDs: [])
		}

		Self.logger.info("CloudKitArticlesZone: scanArticleContentRecords: querying all Article records")
		let predicate = Self.matchAllPredicate
		let ckQuery = CKQuery(recordType: CloudKitArticle.recordType, predicate: predicate)

		var totalCount = 0
		var starredCount = 0
		var unreadCount = 0
		var readCount = 0
		var orphanedCount = 0
		var contentRecordIDByStatusID = [CKRecord.ID: CKRecord.ID]()
		var orphanedContentRecordIDs = [CKRecord.ID]()

		try await queryPaginated(ckQuery, desiredKeys: [CloudKitArticle.Fields.articleStatus]) { pageRecords in
			try Task.checkCancellation()
			for record in pageRecords {
				guard let reference = record[CloudKitArticle.Fields.articleStatus] as? CKRecord.Reference else {
					orphanedCount += 1
					orphanedContentRecordIDs.append(record.recordID)
					continue
				}
				if let statusInfo = statusByRecordID[reference.recordID] {
					contentRecordIDByStatusID[reference.recordID] = record.recordID
					if statusInfo.starred {
						starredCount += 1
					} else if statusInfo.read {
						readCount += 1
					} else {
						unreadCount += 1
					}
				} else {
					orphanedCount += 1
					orphanedContentRecordIDs.append(record.recordID)
				}
			}
			totalCount += pageRecords.count
			logCloudKitSubActivity(owner: owner, kind: .scanCloudKitArticleRecords, message: "\(pageRecords.count) records")
			await progress(ArticleRecordScanResult(total: totalCount, starred: starredCount, unread: unreadCount, read: readCount, orphaned: orphanedCount, contentRecordIDByStatusID: [:], orphanedContentRecordIDs: []))
		}

		Self.logger.info("CloudKitArticlesZone: scanArticleContentRecords: final — total: \(totalCount, privacy: .public), starred: \(starredCount, privacy: .public), unread: \(unreadCount, privacy: .public), read: \(readCount, privacy: .public), orphaned: \(orphanedCount, privacy: .public)")
		return ArticleRecordScanResult(total: totalCount, starred: starredCount, unread: unreadCount, read: readCount, orphaned: orphanedCount, contentRecordIDByStatusID: contentRecordIDByStatusID, orphanedContentRecordIDs: orphanedContentRecordIDs)
	}

	func handleModifyArticlesError(_ error: Error, statusUpdates: [CloudKitArticleStatusUpdate]) async throws {
		if case CloudKitZoneError.userDeletedZone = error {
			try await createZoneRecord()
			_ = try await modifyArticles(statusUpdates)
		} else {
			throw error
		}
	}

	func statusID(_ id: String) -> String {
		return "s|\(id)"
	}

	func articleID(_ id: String) -> String {
		return "a|\(id)"
	}

	@MainActor func makeStatusRecord(_ article: Article) -> CKRecord {
		let recordID = CKRecord.ID(recordName: statusID(article.articleID), zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitArticleStatus.recordType, recordID: recordID)
		if let feedExternalID = article.feed?.externalID {
			record[CloudKitArticleStatus.Fields.feedExternalID] = feedExternalID
		}
		record[CloudKitArticleStatus.Fields.read] = article.status.read ? "1" : "0"
		record[CloudKitArticleStatus.Fields.starred] = article.status.starred ? "1" : "0"
		return record
	}

	@MainActor func makeStatusRecord(_ statusUpdate: CloudKitArticleStatusUpdate) -> CKRecord {
		let recordID = CKRecord.ID(recordName: statusID(statusUpdate.articleID), zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitArticleStatus.recordType, recordID: recordID)

		if let feedExternalID = statusUpdate.article?.feed?.externalID {
			record[CloudKitArticleStatus.Fields.feedExternalID] = feedExternalID
		}

		record[CloudKitArticleStatus.Fields.read] = statusUpdate.isRead ? "1" : "0"
		record[CloudKitArticleStatus.Fields.starred] = statusUpdate.isStarred ? "1" : "0"

		return record
	}
}

extension CloudKitArticlesZone {

	struct PendingArticleRecord: @unchecked Sendable {
		let record: CKRecord
		let contentHTML: String?
		let contentText: String?
	}

	@MainActor func makeArticleRecord(_ article: Article) -> PendingArticleRecord {
		let recordID = CKRecord.ID(recordName: articleID(article.articleID), zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitArticle.recordType, recordID: recordID)

		let articleStatusRecordID = CKRecord.ID(recordName: statusID(article.articleID), zoneID: zoneID)
		record[CloudKitArticle.Fields.articleStatus] = CKRecord.Reference(recordID: articleStatusRecordID, action: .deleteSelf)
		record[CloudKitArticle.Fields.feedURL] = article.feed?.url ?? article.feedID
		record[CloudKitArticle.Fields.uniqueID] = article.uniqueID
		record[CloudKitArticle.Fields.title] = article.title
		record[CloudKitArticle.Fields.url] = article.rawLink
		record[CloudKitArticle.Fields.externalURL] = article.rawExternalLink
		record[CloudKitArticle.Fields.summary] = article.summary
		record[CloudKitArticle.Fields.imageURL] = article.rawImageLink
		record[CloudKitArticle.Fields.datePublished] = article.datePublished
		record[CloudKitArticle.Fields.dateModified] = article.dateModified

		if let authors = article.authors, !authors.isEmpty {
			var parsedAuthors = [String]()
			for author in authors {
				let parsedAuthor = ParsedAuthor(name: author.name,
												url: author.url,
												avatarURL: author.avatarURL,
												emailAddress: author.emailAddress)
				if let data = try? Self.jsonEncoder.encode(parsedAuthor), let encodedParsedAuthor = String(data: data, encoding: .utf8) {
					parsedAuthors.append(encodedParsedAuthor)
				}
			}
			record[CloudKitArticle.Fields.parsedAuthors] = parsedAuthors
		}

		return PendingArticleRecord(record: record, contentHTML: article.contentHTML, contentText: article.contentText)
	}

	@discardableResult
	nonisolated static func compressArticlePayloads(_ payloads: [PendingArticleRecord]) -> [URL] {
		var tempURLs = [URL]()
		for payload in payloads {
			let record = payload.record
			var inlineBytes = 0

			if let contentHTML = payload.contentHTML {
				let data = Data(contentHTML.utf8) as NSData
				if let compressedData = try? data.compressed(using: .lzfse) {
					let rawCompressed = compressedData as Data
					if rawCompressed.count > Self.maxInlineCompressedHTMLBytes {
						let tempURL = FileManager.default.temporaryDirectory
							.appendingPathComponent("nnw-ck-\(UUID().uuidString).lzfse")
						if (try? rawCompressed.write(to: tempURL)) != nil {
							record[CloudKitArticle.Fields.contentHTMLAsset] = CKAsset(fileURL: tempURL)
							tempURLs.append(tempURL)
						} else {
							record[CloudKitArticle.Fields.contentHTMLData] = rawCompressed
							inlineBytes += rawCompressed.count
						}
					} else {
						// Never touch `contentHTMLAsset` or `contentHTML` when writing inline `contentHTMLData`:
						// setting an unset key to `nil` still adds it to `CKRecord.changedKeys()`, which causes
						// Production CloudKit to reject the record if that optional field isn't in the schema.
						record[CloudKitArticle.Fields.contentHTMLData] = rawCompressed
						inlineBytes += rawCompressed.count
					}
				} else {
					record[CloudKitArticle.Fields.contentHTML] = contentHTML
					inlineBytes += contentHTML.utf8.count
				}
			}

			if let contentText = payload.contentText {
				let data = Data(contentText.utf8) as NSData
				if let compressedData = try? data.compressed(using: .lzfse) {
					let rawCompressed = compressedData as Data
					// Keep total inline payload safely below CloudKit's 1 MB record limit.
					// When `contentHTML` is already stored, `contentText` is redundant if it would push over budget.
					if inlineBytes == 0 || (inlineBytes + rawCompressed.count) <= Self.maxInlineCombinedCompressedBytes {
						record[CloudKitArticle.Fields.contentTextData] = rawCompressed
						inlineBytes += rawCompressed.count
					}
				} else if inlineBytes == 0 || (inlineBytes + contentText.utf8.count) <= Self.maxInlineCombinedCompressedBytes {
					record[CloudKitArticle.Fields.contentText] = contentText
					inlineBytes += contentText.utf8.count
				}
			}
		}
		return tempURLs
	}

	nonisolated static func removeTempAssetFiles(_ urls: [URL]) {
		guard !urls.isEmpty else {
			return
		}
		for url in urls {
			try? FileManager.default.removeItem(at: url)
		}
	}
}
