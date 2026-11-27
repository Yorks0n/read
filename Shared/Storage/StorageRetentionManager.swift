//
//  StorageRetentionManager.swift
//  NetNewsWire
//

import Foundation
import os
import RSCore
import Account
import ArticlesDatabase
import Images

struct LocalStorageUsage: Equatable, Sendable {
	let databasesBytes: Int64
	let imageCacheBytes: Int64
	let translationCacheBytes: Int64
	let tempCacheBytes: Int64

	var totalBytes: Int64 {
		databasesBytes + imageCacheBytes + translationCacheBytes + tempCacheBytes
	}

	static let zero = LocalStorageUsage(databasesBytes: 0, imageCacheBytes: 0, translationCacheBytes: 0, tempCacheBytes: 0)
}

/// Coordinates RSS article retention policies, periodic local image/database cache maintenance,
/// temporary asset cleanup, and iCloud data auto-cleanup preferences across macOS and iOS.
@MainActor final class StorageRetentionManager {

	static let shared = StorageRetentionManager()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "StorageRetentionManager")
	private static let lastMaintenanceDateKey = "nnw.storage.lastMaintenanceDate"
	private static let lastVacuumDateKey = "nnw.storage.lastVacuumDate"
	private static let maintenanceInterval: TimeInterval = 6 * 60 * 60 // 6 hours
	private static let vacuumInterval: TimeInterval = 7 * 24 * 60 * 60 // 7 days
	nonisolated private static let tempAssetPrefix = "nnw-ck-"
	nonisolated private static let tempAssetExpirationInterval: TimeInterval = 60 * 60 // 1 hour

	private var isRunningMaintenance = false

	private init() {}

	func start() {
		syncRetentionFromUbiquitousStoreIfNeeded()

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(ubiquitousStoreDidChange(_:)),
			name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
			object: NSUbiquitousKeyValueStore.default
		)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(accountRefreshDidFinish(_:)),
			name: .AccountRefreshDidFinish,
			object: nil
		)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(appDidBecomeActive(_:)),
			name: .appDidBecomeActive,
			object: nil
		)

		Task { @MainActor in
			try? await Task.sleep(for: .seconds(5))
			await runPeriodicMaintenanceIfNeeded()
		}
	}

	// MARK: - Retention Policy (News Explorer defaults: Unread Forever, Read 30 Days)

	var unreadRetention: ArticleRetentionPeriod {
		get {
			ArticleRetentionPolicy.current.unreadRetention
		}
		set {
			var policy = ArticleRetentionPolicy.current
			policy.unreadRetention = newValue
			ArticleRetentionPolicy.current = policy
			NSUbiquitousKeyValueStore.default.set(Int64(newValue.rawValue), forKey: ArticleRetentionPolicy.unreadRetentionDaysKey)
		}
	}

	var readRetention: ArticleRetentionPeriod {
		get {
			ArticleRetentionPolicy.current.readRetention
		}
		set {
			var policy = ArticleRetentionPolicy.current
			policy.readRetention = newValue
			ArticleRetentionPolicy.current = policy
			NSUbiquitousKeyValueStore.default.set(Int64(newValue.rawValue), forKey: ArticleRetentionPolicy.readRetentionDaysKey)
		}
	}

	// MARK: - Local Image Cache Preferences

	static let imageCacheSizeOptionsMB = [50, 100, 200, 300, 500]
	static let imageCacheAgeOptionsDays = [7, 14, 30, 60, 90]

	var imageCacheMaxMegabytes: Int {
		get { ImageCacheManager.maxCacheMegabytes }
		set { ImageCacheManager.maxCacheMegabytes = newValue }
	}

	var imageCacheMaxAgeDays: Int {
		get { ImageCacheManager.maxUnusedImageAgeDays }
		set { ImageCacheManager.maxUnusedImageAgeDays = newValue }
	}

	// MARK: - iCloud Auto-Cleanup Preferences

	var cloudKitAutoCleanUpInterval: CloudKitAutoCleanUpInterval {
		get { AccountManager.shared.cloudKitAutoCleanUpInterval }
		set { AccountManager.shared.cloudKitAutoCleanUpInterval = newValue }
	}

	var cloudKitAutoDeleteStaleStatuses: Bool {
		get { AccountManager.shared.cloudKitAutoDeleteStaleStatuses }
		set { AccountManager.shared.cloudKitAutoDeleteStaleStatuses = newValue }
	}

	var lastCloudKitCleanUpDate: Date? {
		AccountManager.shared.lastCloudKitCleanUpDate
	}

	// MARK: - Storage Inspection & Cleanup Actions

	func calculateLocalStorageUsage() async -> LocalStorageUsage {
		let imageCacheBytes = await ImageCacheManager.currentDiskUsageBytes()
		let translationStats = await TranslationCacheStore.shared.calculateDiskStats()
		let dataFolderURL = AppConfig.dataFolder
		let imagesDBPath = ImageDatabase.shared.databasePath
		let excludedPaths = Set([imagesDBPath, "\(imagesDBPath)-wal", "\(imagesDBPath)-shm"])
		let urlCacheDiskBytes = Int64(URLCache.shared.currentDiskUsage)

		let (databasesBytes, tempFilesBytes) = await Task.detached(priority: .utility) { () -> (Int64, Int64) in
			let dbBytes = Self.directorySizeBytes(at: dataFolderURL, excludingPaths: excludedPaths)
			let ckTempBytes = Self.tempAssetFilesSizeBytes()
			return (dbBytes, ckTempBytes)
		}.value

		return LocalStorageUsage(
			databasesBytes: databasesBytes,
			imageCacheBytes: imageCacheBytes,
			translationCacheBytes: translationStats.totalBytes,
			tempCacheBytes: urlCacheDiskBytes + tempFilesBytes
		)
	}

	/// Applies the current unread/read retention policy across all accounts, prunes expired images,
	/// removes orphaned temp files, and compacts SQLite databases to reclaim disk space.
	@discardableResult
	func applyRetentionPolicyAndCompactNow() async -> Int {
		let purgedArticles = await purgeExpiredArticlesAcrossAllAccounts()
		_ = await ImageCacheManager.pruneCache()
		_ = await TranslationCacheStore.shared.pruneCache()
		await cleanUpOrphanedTempFiles()
		await compactDatabases()
		UserDefaults.standard.set(Date(), forKey: Self.lastMaintenanceDateKey)
		UserDefaults.standard.set(Date(), forKey: Self.lastVacuumDateKey)
		return purgedArticles
	}

	/// Clears cached article images/thumbnails (keeping feed icons), `URLCache.shared`, and temp files.
	@discardableResult
	func clearLocalImageAndWebCacheNow() async -> Int {
		let removedImages = await ImageCacheManager.clearArticleImages()
		_ = await TranslationCacheStore.shared.clearPurgeableCache()
		URLCache.shared.removeAllCachedResponses()
		await cleanUpOrphanedTempFiles(ignoreAge: true)
		await ImageDatabase.shared.vacuum()
		return removedImages
	}

	/// Runs an immediate CloudKit cleanup pass using the active iCloud account.
	@discardableResult
	func runCloudKitCleanUpNow() async throws -> Int {
		guard let iCloudAccount = AccountManager.shared.iCloudAccount else {
			return 0
		}
		return try await iCloudAccount.runCloudKitAutoCleanUpNow()
	}

	@discardableResult
	func purgeExpiredArticlesAcrossAllAccounts() async -> Int {
		let policy = ArticleRetentionPolicy.current
		var totalPurged = 0
		for account in AccountManager.shared.accounts {
			totalPurged += await account.purgeExpiredArticles(policy: policy)
		}
		if totalPurged > 0 {
			Self.logger.info("StorageRetentionManager: purged \(totalPurged, privacy: .public) expired RSS articles")
		}
		return totalPurged
	}

	// MARK: - Periodic Maintenance

	func runPeriodicMaintenanceIfNeeded() async {
		guard !isRunningMaintenance else {
			return
		}
		if let lastRun = UserDefaults.standard.object(forKey: Self.lastMaintenanceDateKey) as? Date,
		   Date().timeIntervalSince(lastRun) < Self.maintenanceInterval {
			return
		}

		isRunningMaintenance = true
		defer {
			isRunningMaintenance = false
		}

		UserDefaults.standard.set(Date(), forKey: Self.lastMaintenanceDateKey)

		let purgedCount = await purgeExpiredArticlesAcrossAllAccounts()
		let imageResult = await ImageCacheManager.pruneCache()
		_ = await TranslationCacheStore.shared.pruneCache()
		await cleanUpOrphanedTempFiles()

		let lastVacuum = UserDefaults.standard.object(forKey: Self.lastVacuumDateKey) as? Date
		let needsVacuum = purgedCount >= 50 || lastVacuum == nil || Date().timeIntervalSince(lastVacuum!) >= Self.vacuumInterval
		if needsVacuum {
			await compactDatabases()
			UserDefaults.standard.set(Date(), forKey: Self.lastVacuumDateKey)
		}

		if purgedCount > 0 || imageResult.removedFiles > 0 {
			Self.logger.info("StorageRetentionManager: maintenance purged \(purgedCount, privacy: .public) articles and \(imageResult.removedFiles, privacy: .public) cached images")
		}
	}
}

private extension StorageRetentionManager {

	func compactDatabases() async {
		await AccountManager.shared.vacuumAccountDatabases()
		await ImageDatabase.shared.vacuum()
	}

	func cleanUpOrphanedTempFiles(ignoreAge: Bool = false) async {
		await Task.detached(priority: .utility) {
			let tempDir = FileManager.default.temporaryDirectory
			let cutoff = Date().addingTimeInterval(-Self.tempAssetExpirationInterval)
			guard let urls = try? FileManager.default.contentsOfDirectory(
				at: tempDir,
				includingPropertiesForKeys: [.contentModificationDateKey]
			) else {
				return
			}
			for url in urls where url.lastPathComponent.hasPrefix(Self.tempAssetPrefix) {
				if ignoreAge {
					try? FileManager.default.removeItem(at: url)
					continue
				}
				let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
				if modDate < cutoff {
					try? FileManager.default.removeItem(at: url)
				}
			}
		}.value
	}

	nonisolated static func directorySizeBytes(at url: URL, excludingPaths: Set<String>) -> Int64 {
		guard let enumerator = FileManager.default.enumerator(
			at: url,
			includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
			options: [.skipsHiddenFiles]
		) else {
			return 0
		}
		var total: Int64 = 0
		for case let fileURL as URL in enumerator {
			if excludingPaths.contains(fileURL.path) {
				continue
			}
			guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
				  values.isRegularFile == true,
				  let size = values.fileSize else {
				continue
			}
			total += Int64(size)
		}
		return total
	}

	nonisolated static func tempAssetFilesSizeBytes() -> Int64 {
		let tempDir = FileManager.default.temporaryDirectory
		guard let urls = try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: [.fileSizeKey]) else {
			return 0
		}
		var total: Int64 = 0
		for url in urls where url.lastPathComponent.hasPrefix(Self.tempAssetPrefix) {
			if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
				total += Int64(size)
			}
		}
		return total
	}

	func syncRetentionFromUbiquitousStoreIfNeeded() {
		let store = NSUbiquitousKeyValueStore.default
		let defaults = UserDefaults.standard
		if defaults.object(forKey: ArticleRetentionPolicy.unreadRetentionDaysKey) == nil,
		   store.object(forKey: ArticleRetentionPolicy.unreadRetentionDaysKey) != nil {
			let raw = Int(store.longLong(forKey: ArticleRetentionPolicy.unreadRetentionDaysKey))
			defaults.set(raw, forKey: ArticleRetentionPolicy.unreadRetentionDaysKey)
		}
		if defaults.object(forKey: ArticleRetentionPolicy.readRetentionDaysKey) == nil,
		   store.object(forKey: ArticleRetentionPolicy.readRetentionDaysKey) != nil {
			let raw = Int(store.longLong(forKey: ArticleRetentionPolicy.readRetentionDaysKey))
			defaults.set(raw, forKey: ArticleRetentionPolicy.readRetentionDaysKey)
		}
	}

	@objc nonisolated func ubiquitousStoreDidChange(_ notification: Notification) {
		Task { @MainActor in
			let store = NSUbiquitousKeyValueStore.default
			let defaults = UserDefaults.standard
			if store.object(forKey: ArticleRetentionPolicy.unreadRetentionDaysKey) != nil {
				let raw = Int(store.longLong(forKey: ArticleRetentionPolicy.unreadRetentionDaysKey))
				defaults.set(raw, forKey: ArticleRetentionPolicy.unreadRetentionDaysKey)
			}
			if store.object(forKey: ArticleRetentionPolicy.readRetentionDaysKey) != nil {
				let raw = Int(store.longLong(forKey: ArticleRetentionPolicy.readRetentionDaysKey))
				defaults.set(raw, forKey: ArticleRetentionPolicy.readRetentionDaysKey)
			}
		}
	}

	@objc func accountRefreshDidFinish(_ notification: Notification) {
		Task { @MainActor in
			await runPeriodicMaintenanceIfNeeded()
		}
	}

	@objc func appDidBecomeActive(_ notification: Notification) {
		Task { @MainActor in
			await runPeriodicMaintenanceIfNeeded()
		}
	}
}
