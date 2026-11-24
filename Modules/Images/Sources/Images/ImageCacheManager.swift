//
//  ImageCacheManager.swift
//  Images
//

import Foundation

/// Public facade for configuring, inspecting, pruning, and clearing the local image & thumbnail cache.
@MainActor public enum ImageCacheManager {

	public static var defaultMaxMegabytes: Int {
		DownloadedImageCache.defaultMaximumStoredMegabytes
	}

	public static var defaultMaxUnusedImageAgeDays: Int {
		DownloadedImageCache.defaultMaximumUnusedImageAgeDays
	}

	public static var maxCacheMegabytes: Int {
		get {
			let stored = UserDefaults.standard.integer(forKey: DownloadedImageCache.maxCacheMegabytesKey)
			return stored > 0 ? max(stored, 25) : defaultMaxMegabytes
		}
		set {
			UserDefaults.standard.set(max(newValue, 25), forKey: DownloadedImageCache.maxCacheMegabytesKey)
		}
	}

	public static var maxUnusedImageAgeDays: Int {
		get {
			let stored = UserDefaults.standard.integer(forKey: DownloadedImageCache.maxUnusedImageAgeDaysKey)
			return stored > 0 ? max(stored, 1) : defaultMaxUnusedImageAgeDays
		}
		set {
			UserDefaults.standard.set(max(newValue, 1), forKey: DownloadedImageCache.maxUnusedImageAgeDaysKey)
		}
	}

	/// Total bytes on disk used by cached images and `Images.db`.
	public static func currentDiskUsageBytes() async -> Int64 {
		let folderBytes = await DownloadedImageCache.shared.currentDiskUsageBytes()
		let dbPath = ImageDatabase.shared.databasePath
		let dbPaths = [dbPath, "\(dbPath)-wal", "\(dbPath)-shm"]
		var dbBytes: Int64 = 0
		for path in dbPaths {
			if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
			   let size = attrs[.size] as? NSNumber {
				dbBytes += size.int64Value
			}
		}
		return folderBytes + dbBytes
	}

	/// Prunes cached images that exceed the configured disk size limit or unused age limit.
	@discardableResult
	public static func pruneCache() async -> (removedFiles: Int, remainingByteCount: Int) {
		await DownloadedImageCache.shared.removeImagesOverSizeLimit()
	}

	/// Removes all cached article images & thumbnails (preserving feed icons) and clears in-memory thumbnail cache.
	@discardableResult
	public static func clearArticleImages() async -> Int {
		ThumbnailDownloader.shared.emptyMemoryCache()
		return await DownloadedImageCache.shared.clearNonIconImages()
	}
}
