//
//  ArchiveStorage.swift
//  NetNewsWire
//
//  Isolated offline persistence for archived articles (parsed HTML, metadata, and local images),
//  physically separated from purgeable article/image caches (Section 5.4).
//

import Foundation
import os
import Articles
import Account

extension Notification.Name {
	static let archiveStorageDidChange = Notification.Name("ArchiveStorageDidChangeNotification")
}

enum ArchiveState: String, Codable, Sendable {
	case unarchived
	case saving
	case archived
	case failed
}

struct ArchivedArticleMetadata: Codable, Sendable {
	let accountID: String
	let articleID: String
	let title: String
	let feedName: String?
	let url: String?
	let archivedAt: Date
	let downloadedImageCount: Int
}

@MainActor final class ArchiveStorage {

	static let shared = ArchiveStorage()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "ArchiveStorage")
	private nonisolated static let maxImagesPerArticle = 24
	private nonisolated static let maxImageBytes = 8 * 1024 * 1024

	private(set) var statesByKey = [String: ArchiveState]()
	private(set) var archivedDatesByKey = [String: Date]()
	private(set) var totalDiskBytes: Int64 = 0
	private(set) var archivedFolderCount: Int = 0

	private let baseDirectoryURL: URL

	private init() {
		let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
			?? FileManager.default.temporaryDirectory
		let dir = appSupport.appendingPathComponent("Rillink", isDirectory: true)
			.appendingPathComponent("ArchiveStorage", isDirectory: true)
		self.baseDirectoryURL = dir
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleStatusesDidChange(_:)),
			name: .StatusesDidChange,
			object: nil
		)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleAccountDidDownloadArticles(_:)),
			name: .AccountDidDownloadArticles,
			object: nil
		)

		Task { @MainActor in
			await refreshDiskStats()
			await backfillExistingStarredArticlesIfNeeded()
		}
	}

	private func backfillExistingStarredArticlesIfNeeded() async {
		let starred = await AccountManager.shared.fetchArticlesAsync(.starred(nil))
		for article in starred where !article.isTrashedArticle {
			let htmlURL = articleDirectoryURL(accountID: article.accountID, articleID: article.articleID)
				.appendingPathComponent("content.html")
			if !FileManager.default.fileExists(atPath: htmlURL.path) {
				archive(article)
			}
		}
	}

	// MARK: - Public API

	func state(for article: Article) -> ArchiveState {
		if let explicit = statesByKey[storageKey(for: article)] {
			return explicit
		}
		return article.status.starred ? .archived : .unarchived
	}

	func archivedDate(for article: Article) -> Date? {
		archivedDatesByKey[storageKey(for: article)] ?? article.status.dateArrived
	}

	var formattedDiskUsage: String {
		ByteCountFormatter.string(fromByteCount: totalDiskBytes, countStyle: .file)
	}

	func archive(_ article: Article) {
		let key = storageKey(for: article)
		statesByKey[key] = .saving
		NotificationCenter.default.post(name: .archiveStorageDidChange, object: self)

		let folderURL = articleDirectoryURL(accountID: article.accountID, articleID: article.articleID)
		let html = article.contentHTML ?? article.contentText ?? article.summary ?? ""
		let title = article.title ?? ""
		let feedName = article.feed?.nameForDisplay
		let preferredLink = article.preferredLink
		let accountID = article.accountID
		let articleID = article.articleID
		let archivedAt = Date()

		Task.detached(priority: .utility) {
			do {
				try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
				let imagesDir = folderURL.appendingPathComponent("images", isDirectory: true)
				try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)

				let (rewrittenHTML, downloadedCount) = await Self.downloadAndRewriteImages(
					in: html,
					baseURLString: preferredLink,
					imagesDirectory: imagesDir
				)

				let htmlURL = folderURL.appendingPathComponent("content.html")
				try rewrittenHTML.write(to: htmlURL, atomically: true, encoding: .utf8)

				let metadata = ArchivedArticleMetadata(
					accountID: accountID,
					articleID: articleID,
					title: title,
					feedName: feedName,
					url: preferredLink,
					archivedAt: archivedAt,
					downloadedImageCount: downloadedCount
				)
				let metaData = try JSONEncoder().encode(metadata)
				try metaData.write(to: folderURL.appendingPathComponent("metadata.json"), options: .atomic)

				await MainActor.run {
					self.statesByKey[key] = .archived
					self.archivedDatesByKey[key] = archivedAt
				}
				await self.refreshDiskStats()
			} catch {
				await MainActor.run {
					self.statesByKey[key] = .failed
					Self.logger.error("ArchiveStorage: failed archiving article \(articleID, privacy: .public): \(error.localizedDescription, privacy: .public)")
					NotificationCenter.default.post(name: .archiveStorageDidChange, object: self)
				}
			}
		}
	}

	func removeArchivedContent(accountID: String, articleID: String) {
		let key = "\(accountID)|\(articleID)"
		statesByKey[key] = .unarchived
		archivedDatesByKey[key] = nil
		let folderURL = articleDirectoryURL(accountID: accountID, articleID: articleID)
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: folderURL)
			await self.refreshDiskStats()
		}
	}

	func archivedHTML(for article: Article) -> String? {
		let htmlURL = articleDirectoryURL(accountID: article.accountID, articleID: article.articleID)
			.appendingPathComponent("content.html")
		return try? String(contentsOf: htmlURL, encoding: .utf8)
	}

	// MARK: - Permanent Offline Translations (L3 Archive Mirror)

	func saveArchivedTranslation(_ record: ArticleTranslationRecord, accountID: String) {
		let fileURL = archivedTranslationFileURL(
			accountID: accountID,
			articleID: record.articleID,
			targetLanguageCode: record.targetLanguageCode
		)
		Task.detached(priority: .utility) {
			let dir = fileURL.deletingLastPathComponent()
			try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
			let encoder = JSONEncoder()
			encoder.dateEncodingStrategy = .iso8601
			guard let data = try? encoder.encode(record) else {
				return
			}
			try? data.write(to: fileURL, options: .atomic)
			await self.refreshDiskStats()
		}
	}

	func archivedTranslationRecord(
		accountID: String,
		articleID: String,
		targetLanguageCode: String,
		expectedContentHash: String
	) async -> ArticleTranslationRecord? {
		let fileURL = archivedTranslationFileURL(
			accountID: accountID,
			articleID: articleID,
			targetLanguageCode: targetLanguageCode
		)
		return await Task.detached(priority: .userInitiated) {
			guard let data = try? Data(contentsOf: fileURL) else {
				return nil
			}
			let decoder = JSONDecoder()
			decoder.dateDecodingStrategy = .iso8601
			guard let decoded = try? decoder.decode(ArticleTranslationRecord.self, from: data),
				  decoded.contentHash == expectedContentHash else {
				return nil
			}
			return decoded
		}.value
	}

	func removeArchivedTranslation(accountID: String, articleID: String, targetLanguageCode: String) {
		let fileURL = archivedTranslationFileURL(
			accountID: accountID,
			articleID: articleID,
			targetLanguageCode: targetLanguageCode
		)
		Task.detached(priority: .utility) {
			try? FileManager.default.removeItem(at: fileURL)
			await self.refreshDiskStats()
		}
	}

	private func archivedTranslationFileURL(accountID: String, articleID: String, targetLanguageCode: String) -> URL {
		let safeLang = sanitizePathComponent(targetLanguageCode)
		return articleDirectoryURL(accountID: accountID, articleID: articleID)
			.appendingPathComponent("translations", isDirectory: true)
			.appendingPathComponent("\(safeLang).json")
	}

	func refreshDiskStats() async {
		let root = baseDirectoryURL
		let result: (Int64, Int, [String: Date]) = await Task.detached(priority: .utility) {
			Self.scanDiskStats(at: root)
		}.value

		totalDiskBytes = result.0
		archivedFolderCount = result.1
		for (k, v) in result.2 {
			archivedDatesByKey[k] = v
		}
		NotificationCenter.default.post(name: .archiveStorageDidChange, object: self)
	}

	private nonisolated static func scanDiskStats(at root: URL) -> (Int64, Int, [String: Date]) {
		let fm = FileManager.default
		var bytes: Int64 = 0
		var count = 0
		var dates = [String: Date]()

		guard let enumerator = fm.enumerator(
			at: root,
			includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
			options: [.skipsHiddenFiles]
		) else {
			return (0, 0, [:])
		}

		for case let fileURL as URL in enumerator {
			guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
				  values.isRegularFile == true else {
				continue
			}
			bytes += Int64(values.fileSize ?? 0)
			if fileURL.lastPathComponent == "metadata.json",
			   let data = try? Data(contentsOf: fileURL),
			   let meta = try? JSONDecoder().decode(ArchivedArticleMetadata.self, from: data) {
				count += 1
				dates["\(meta.accountID)|\(meta.articleID)"] = meta.archivedAt
			}
		}

		return (bytes, count, dates)
	}

	// MARK: - Notifications

	@objc private func handleStatusesDidChange(_ notification: Notification) {
		guard let statusKey = notification.userInfo?[Account.UserInfoKey.statusKey] as? ArticleStatus.Key,
			  statusKey == .starred,
			  let flag = notification.userInfo?[Account.UserInfoKey.statusFlag] as? Bool else {
			return
		}

		if let articles = notification.userInfo?[Account.UserInfoKey.articles] as? Set<Article>, !articles.isEmpty {
			for article in articles {
				if flag {
					archive(article)
				} else {
					removeArchivedContent(accountID: article.accountID, articleID: article.articleID)
				}
			}
			return
		}

		guard let account = notification.object as? Account,
			  let articleIDs = notification.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String>,
			  !articleIDs.isEmpty else {
			return
		}

		if flag {
			Task { @MainActor in
				let fetched = await account.fetchArticlesAsync(.articleIDs(articleIDs))
				for article in fetched where article.status.starred && !article.isTrashedArticle {
					self.archive(article)
				}
			}
		} else {
			for articleID in articleIDs {
				removeArchivedContent(accountID: account.accountID, articleID: articleID)
			}
		}
	}

	@objc private func handleAccountDidDownloadArticles(_ notification: Notification) {
		var candidates = Set<Article>()
		if let newArticles = notification.userInfo?[Account.UserInfoKey.newArticles] as? Set<Article> {
			candidates.formUnion(newArticles)
		}
		if let updatedArticles = notification.userInfo?[Account.UserInfoKey.updatedArticles] as? Set<Article> {
			candidates.formUnion(updatedArticles)
		}
		for article in candidates where article.status.starred && !article.isTrashedArticle {
			let htmlURL = articleDirectoryURL(accountID: article.accountID, articleID: article.articleID)
				.appendingPathComponent("content.html")
			if !FileManager.default.fileExists(atPath: htmlURL.path) {
				archive(article)
			}
		}
	}

	// MARK: - Private Helpers

	private func storageKey(for article: Article) -> String {
		"\(article.accountID)|\(article.articleID)"
	}

	private func articleDirectoryURL(accountID: String, articleID: String) -> URL {
		let safeAccount = sanitizePathComponent(accountID)
		let safeArticle = sanitizePathComponent(articleID)
		return baseDirectoryURL
			.appendingPathComponent(safeAccount, isDirectory: true)
			.appendingPathComponent(safeArticle, isDirectory: true)
	}

	private func sanitizePathComponent(_ raw: String) -> String {
		let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
		let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
		let s = String(cleaned)
		return s.isEmpty ? "item" : String(s.prefix(96))
	}

	private nonisolated static func downloadAndRewriteImages(
		in html: String,
		baseURLString: String?,
		imagesDirectory: URL
	) async -> (String, Int) {
		guard !html.isEmpty else {
			return (html, 0)
		}

		let pattern = #"<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["']"#
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return (html, 0)
		}

		let baseURL = baseURLString.flatMap { URL(string: $0) }
		let nsHTML = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
		guard !matches.isEmpty else {
			return (html, 0)
		}

		var rewritten = html
		var downloaded = 0
		var seenURLs = [String: String]()

		let sessionConfig = URLSessionConfiguration.ephemeral
		sessionConfig.timeoutIntervalForRequest = 10
		sessionConfig.timeoutIntervalForResource = 15
		let session = URLSession(configuration: sessionConfig)

		for match in matches.prefix(Self.maxImagesPerArticle) {
			guard match.numberOfRanges > 1 else {
				continue
			}
			let rawSrc = nsHTML.substring(with: match.range(at: 1))
			guard !rawSrc.hasPrefix("data:"), !rawSrc.hasPrefix("file:") else {
				continue
			}
			if seenURLs[rawSrc] != nil {
				continue
			}
			guard let resolvedURL = URL(string: rawSrc, relativeTo: baseURL)?.absoluteURL,
				  let scheme = resolvedURL.scheme?.lowercased(),
				  scheme == "http" || scheme == "https" else {
				continue
			}

			do {
				let (data, response) = try await session.data(from: resolvedURL)
				guard data.count > 0, data.count <= Self.maxImageBytes else {
					continue
				}
				if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
					continue
				}
				let ext = resolvedURL.pathExtension.isEmpty ? "img" : String(resolvedURL.pathExtension.prefix(6))
				let filename = "img_\(downloaded).\(ext)"
				let fileURL = imagesDirectory.appendingPathComponent(filename)
				try data.write(to: fileURL, options: .atomic)
				seenURLs[rawSrc] = fileURL.absoluteString
				downloaded += 1
			} catch {
				continue
			}
		}

		for (remote, local) in seenURLs {
			rewritten = rewritten.replacingOccurrences(of: remote, with: local)
		}

		return (rewritten, downloaded)
	}
}
