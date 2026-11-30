//
//  TranslationCacheStore.swift
//  Rillink
//
//  3-tier local translation storage:
//  - L1: In-memory LRU cache (instant revisit & theme reload restoration)
//  - L2: Purgeable incremental disk cache (Caches/Rillink/TranslationCache)
//  - L3: Permanent offline Archive mirror (ArchiveStorage/<account>/<article>/translations)
//

import Foundation
import os
#if canImport(UIKit)
import UIKit
#endif
import Articles
import Account
import RSCore

struct TranslationCacheStats: Equatable, Sendable {
	let entryCount: Int
	let totalBytes: Int64

	static let zero = TranslationCacheStats(entryCount: 0, totalBytes: 0)
}

@MainActor final class TranslationCacheStore {

	static let shared = TranslationCacheStore()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "TranslationCacheStore")
	nonisolated private static let maxMemoryEntries = 32
	nonisolated private static let maxDiskBytes: Int64 = 50 * 1024 * 1024 // 50 MB
	nonisolated private static let maxDiskAgeDays = 30

	private let diskCacheURL: URL
	private var memoryCache = [String: ArticleTranslationRecord]()
	private var memoryOrder = [String]()
	private var latestKeyByArticleKey = [String: String]()
	private var hasStarted = false

	private init() {
		let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
			?? FileManager.default.temporaryDirectory
		let dir = caches
			.appendingPathComponent("Rillink", isDirectory: true)
			.appendingPathComponent("TranslationCache", isDirectory: true)
		self.diskCacheURL = dir
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
	}

	func start() {
		guard !hasStarted else {
			return
		}
		hasStarted = true

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleStatusesDidChange(_:)),
			name: .StatusesDidChange,
			object: nil
		)

		#if canImport(UIKit)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleMemoryWarning),
			name: UIApplication.didReceiveMemoryWarningNotification,
			object: nil
		)
		#endif
	}

	// MARK: - Lookup (L1 -> L2 -> L3 Archive)

	func loadRecord(
		localKey: String,
		accountID: String?,
		articleID: String?,
		targetLanguageCode: String,
		contentHash: String
	) async -> ArticleTranslationRecord? {
		// L1: Memory LRU
		if var mem = memoryCache[localKey] {
			mem.lastAccessedAt = Date()
			insertMemory(mem)
			return mem
		}

		// L2: Purgeable Disk Cache
		let fileURL = diskFileURL(for: localKey)
		let diskRecord: ArticleTranslationRecord? = await Task.detached(priority: .userInitiated) {
			Self.readRecord(at: fileURL)
		}.value
		if let diskRecord {
			var updated = diskRecord
			updated.lastAccessedAt = Date()
			insertMemory(updated)
			// Touch modification date in background for LRU accuracy.
			Task.detached(priority: .utility) {
				try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
			}
			return updated
		}

		// L3: Permanent Offline Archive Mirror
		if let accountID, let articleID {
			if let archivedRecord = await ArchiveStorage.shared.archivedTranslationRecord(
				accountID: accountID,
				articleID: articleID,
				targetLanguageCode: targetLanguageCode,
				expectedContentHash: contentHash
			) {
				insertMemory(archivedRecord)
				return archivedRecord
			}
		}

		return nil
	}

	/// Saves a complete or partial translation record to L1, L2, and (if archived) L3.
	func saveRecord(
		_ record: ArticleTranslationRecord,
		accountID: String?,
		isArchived: Bool,
		persistToDisk: Bool
	) {
		insertMemory(record)
		if let accountID {
			latestKeyByArticleKey["\(accountID)|\(record.articleID)"] = record.localKey
		}

		guard persistToDisk else {
			return
		}

		let fileURL = diskFileURL(for: record.localKey)
		Task.detached(priority: .utility) {
			Self.writeRecord(record, to: fileURL)
		}

		if isArchived, let accountID {
			ArchiveStorage.shared.saveArchivedTranslation(record, accountID: accountID)
		}

		NotificationCenter.default.post(name: .translationCacheDidChange, object: self)
	}

	func removeRecord(localKey: String, accountID: String?, articleID: String?, targetLanguageCode: String) {
		memoryCache.removeValue(forKey: localKey)
		memoryOrder.removeAll { $0 == localKey }
		let fileURL = diskFileURL(for: localKey)
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: fileURL)
		}
		if let accountID, let articleID {
			ArchiveStorage.shared.removeArchivedTranslation(
				accountID: accountID,
				articleID: articleID,
				targetLanguageCode: targetLanguageCode
			)
		}
		NotificationCenter.default.post(name: .translationCacheDidChange, object: self)
	}

	// MARK: - Maintenance & Stats

	func calculateDiskStats() async -> TranslationCacheStats {
		let dir = diskCacheURL
		return await Task.detached(priority: .utility) {
			Self.scanStats(at: dir)
		}.value
	}

	@discardableResult
	func pruneCache() async -> Int {
		let dir = diskCacheURL
		let removed = await Task.detached(priority: .utility) {
			Self.pruneDirectory(at: dir, maxBytes: Self.maxDiskBytes, maxAgeDays: Self.maxDiskAgeDays)
		}.value
		if removed > 0 {
			Self.logger.info("TranslationCacheStore: pruned \(removed, privacy: .public) expired translation cache files")
			NotificationCenter.default.post(name: .translationCacheDidChange, object: self)
		}
		return removed
	}

	@discardableResult
	func clearPurgeableCache() async -> Int {
		memoryCache.removeAll()
		memoryOrder.removeAll()
		let dir = diskCacheURL
		let removed = await Task.detached(priority: .utility) {
			Self.clearDirectory(at: dir)
		}.value
		Self.logger.info("TranslationCacheStore: cleared \(removed, privacy: .public) cached translation files")
		NotificationCenter.default.post(name: .translationCacheDidChange, object: self)
		return removed
	}

	// MARK: - Notifications

	@objc private func handleStatusesDidChange(_ notification: Notification) {
		guard let statusKey = notification.userInfo?[Account.UserInfoKey.statusKey] as? ArticleStatus.Key,
			  statusKey == .starred,
			  let flag = notification.userInfo?[Account.UserInfoKey.statusFlag] as? Bool,
			  flag == true else {
			return
		}

		// When an already-translated article gets Archived, mirror its translation into permanent L3 ArchiveStorage.
		if let articles = notification.userInfo?[Account.UserInfoKey.articles] as? Set<Article>, !articles.isEmpty {
			for article in articles {
				let articleKey = "\(article.accountID)|\(article.articleID)"
				if let localKey = latestKeyByArticleKey[articleKey],
				   let record = memoryCache[localKey] {
					ArchiveStorage.shared.saveArchivedTranslation(record, accountID: article.accountID)
				}
			}
			return
		}

		guard let account = notification.object as? Account,
			  let articleIDs = notification.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String> else {
			return
		}
		for articleID in articleIDs {
			let articleKey = "\(account.accountID)|\(articleID)"
			if let localKey = latestKeyByArticleKey[articleKey],
			   let record = memoryCache[localKey] {
				ArchiveStorage.shared.saveArchivedTranslation(record, accountID: account.accountID)
			}
		}
	}

	@objc private func handleMemoryWarning() {
		memoryCache.removeAll()
		memoryOrder.removeAll()
	}

	// MARK: - Private Helpers

	private func insertMemory(_ record: ArticleTranslationRecord) {
		memoryCache[record.localKey] = record
		memoryOrder.removeAll { $0 == record.localKey }
		memoryOrder.append(record.localKey)
		while memoryOrder.count > Self.maxMemoryEntries {
			let oldest = memoryOrder.removeFirst()
			memoryCache.removeValue(forKey: oldest)
		}
	}

	private func diskFileURL(for localKey: String) -> URL {
		diskCacheURL.appendingPathComponent("\(localKey).json")
	}

	private nonisolated static func readRecord(at url: URL) -> ArticleTranslationRecord? {
		guard let data = try? Data(contentsOf: url) else {
			return nil
		}
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		return try? decoder.decode(ArticleTranslationRecord.self, from: data)
	}

	private nonisolated static func writeRecord(_ record: ArticleTranslationRecord, to url: URL) {
		let dir = url.deletingLastPathComponent()
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		guard let data = try? encoder.encode(record) else {
			return
		}
		try? data.write(to: url, options: .atomic)
	}

	private nonisolated static func scanStats(at dir: URL) -> TranslationCacheStats {
		guard let urls = try? FileManager.default.contentsOfDirectory(
			at: dir,
			includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
			options: [.skipsHiddenFiles]
		) else {
			return .zero
		}
		var count = 0
		var bytes: Int64 = 0
		for url in urls where url.pathExtension == "json" {
			guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
				  values.isRegularFile == true else {
				continue
			}
			count += 1
			bytes += Int64(values.fileSize ?? 0)
		}
		return TranslationCacheStats(entryCount: count, totalBytes: bytes)
	}

	private nonisolated static func clearDirectory(at dir: URL) -> Int {
		guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
			return 0
		}
		var removed = 0
		for url in urls where url.pathExtension == "json" {
			if (try? FileManager.default.removeItem(at: url)) != nil {
				removed += 1
			}
		}
		return removed
	}

	private nonisolated static func pruneDirectory(at dir: URL, maxBytes: Int64, maxAgeDays: Int) -> Int {
		guard let urls = try? FileManager.default.contentsOfDirectory(
			at: dir,
			includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
			options: [.skipsHiddenFiles]
		) else {
			return 0
		}

		struct Entry {
			let url: URL
			let size: Int64
			let modified: Date
		}

		let cutoff = Date().addingTimeInterval(-TimeInterval(maxAgeDays * 24 * 60 * 60))
		var kept = [Entry]()
		var removed = 0

		for url in urls where url.pathExtension == "json" {
			let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
			let modified = values?.contentModificationDate ?? .distantPast
			let size = Int64(values?.fileSize ?? 0)
			if modified < cutoff {
				try? FileManager.default.removeItem(at: url)
				removed += 1
			} else {
				kept.append(Entry(url: url, size: size, modified: modified))
			}
		}

		var totalBytes = kept.reduce(Int64(0)) { $0 + $1.size }
		if totalBytes > maxBytes {
			kept.sort { $0.modified < $1.modified }
			for entry in kept where totalBytes > maxBytes {
				try? FileManager.default.removeItem(at: entry.url)
				totalBytes -= entry.size
				removed += 1
			}
		}

		return removed
	}
}
