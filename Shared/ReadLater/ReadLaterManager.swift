//
//  ReadLaterManager.swift
//  NetNewsWire
//

import Foundation
#if os(iOS)
import UIKit
#endif
import os
import Account
import Articles
import RSParser
import WebExtractor
import EmailImporter

enum ReadLaterExtractionPreference: String, CaseIterable, Identifiable, Codable, Sendable {
	case automatic
	case fastHTMLOnly
	case webViewOnly

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .automatic:
			return NSLocalizedString("Automatic (Recommended)", comment: "Automatic extraction")
		case .fastHTMLOnly:
			return NSLocalizedString("Fast HTML Only", comment: "Fast HTML extraction")
		case .webViewOnly:
			return NSLocalizedString("Full Web Render (SPA)", comment: "WebView extraction")
		}
	}

	var policy: WebExtractionPolicy {
		switch self {
		case .automatic: return .automatic
		case .fastHTMLOnly: return .fastHTMLOnly
		case .webViewOnly: return .webViewOnly
		}
	}
}

/// Coordinates saving web links (Read Later) and local `.eml` files into NetNewsWire accounts,
/// automatically syncing them via CloudKit when an iCloud account is active.
@MainActor final class ReadLaterManager {

	static let shared = ReadLaterManager()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "ReadLaterManager")
	private static let preferredTargetAccountIDKey = "nnw.readLater.preferredTargetAccountID"
	private static let defaultExtractionModeKey = "nnw.readLater.defaultExtractionMode"
	private static let autoFillClipboardURLKey = "nnw.readLater.autoFillClipboardURL"

	private let webExtractor = WebArticleExtractor()
	private let emailService = IMAPNewsletterSyncService()
	private var isMigratingLocalReadLaterItems = false

	private init() {}

	func start() {
		syncFromUbiquitousStoreIfNeeded()

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(ubiquitousStoreDidChange(_:)),
			name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
			object: NSUbiquitousKeyValueStore.default
		)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(accountsDidChange(_:)),
			name: .UserDidAddAccount,
			object: nil
		)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(accountsDidChange(_:)),
			name: .AccountStateDidChange,
			object: nil
		)

		ExtensionFeedAddRequestFile.readLaterRequestHandler = { [weak self] url, title, htmlSnapshot, requestedAccount in
			guard let self else {
				return
			}
			// Share Extension does not expose an account picker for Read Later; always prefer
			// `defaultTargetAccount` (active iCloud or user's configured Read Later account)
			// so stale/inactive local container IDs never trap shared links off-iCloud.
			let resolvedAccount = self.defaultTargetAccount ?? requestedAccount

			#if os(iOS)
			var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
			backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "SaveSharedReadLater") {
				if backgroundTaskID != .invalid {
					UIApplication.shared.endBackgroundTask(backgroundTaskID)
					backgroundTaskID = .invalid
				}
			}
			#endif

			Task { @MainActor in
				defer {
					#if os(iOS)
					if backgroundTaskID != .invalid {
						UIApplication.shared.endBackgroundTask(backgroundTaskID)
						backgroundTaskID = .invalid
					}
					#endif
				}
				do {
					_ = try await self.saveLink(
						url: url,
						customTitle: title,
						htmlSnapshot: htmlSnapshot,
						account: resolvedAccount
					)
				} catch {
					Self.logger.error("ReadLaterManager: failed saving shared Read Later link: \(error.localizedDescription)")
				}
			}
		}

		Task { @MainActor [weak self] in
			await self?.migrateLocalReadLaterItemsToiCloudIfNeeded()
		}
	}

	// MARK: - Preferences

	/// Optional accountID selected by the user for saving Read Later & Newsletters.
	/// `nil` or empty means Automatic (prefer active iCloud account, else default local account).
	var preferredTargetAccountID: String? {
		get {
			let raw = UserDefaults.standard.string(forKey: Self.preferredTargetAccountIDKey)
			if let raw, !raw.isEmpty {
				return raw
			}
			return nil
		}
		set {
			if let newValue, !newValue.isEmpty {
				UserDefaults.standard.set(newValue, forKey: Self.preferredTargetAccountIDKey)
			} else {
				UserDefaults.standard.removeObject(forKey: Self.preferredTargetAccountIDKey)
			}
		}
	}

	/// Default extraction mode used by Save to Read Later, Share Extension, and Shortcuts.
	var defaultExtractionPreference: ReadLaterExtractionPreference {
		get {
			if let raw = UserDefaults.standard.string(forKey: Self.defaultExtractionModeKey),
			   let pref = ReadLaterExtractionPreference(rawValue: raw) {
				return pref
			}
			if let kvsRaw = NSUbiquitousKeyValueStore.default.string(forKey: Self.defaultExtractionModeKey),
			   let pref = ReadLaterExtractionPreference(rawValue: kvsRaw) {
				UserDefaults.standard.set(pref.rawValue, forKey: Self.defaultExtractionModeKey)
				return pref
			}
			return .automatic
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: Self.defaultExtractionModeKey)
			NSUbiquitousKeyValueStore.default.set(newValue.rawValue, forKey: Self.defaultExtractionModeKey)
		}
	}

	/// Whether opening "Save to Read Later" pre-fills a URL currently on the clipboard.
	var autoFillClipboardURL: Bool {
		get {
			if UserDefaults.standard.object(forKey: Self.autoFillClipboardURLKey) != nil {
				return UserDefaults.standard.bool(forKey: Self.autoFillClipboardURLKey)
			}
			return true
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Self.autoFillClipboardURLKey)
		}
	}

	/// Accounts capable of hosting Read Later and Newsletters synthetic feeds.
	var eligibleAccounts: [Account] {
		AccountManager.shared.sortedActiveAccounts.filter { $0.type == .cloudKit || $0.type == .onMyMac }
	}

	/// Respects `preferredTargetAccountID` if active; otherwise prefers the active iCloud account
	/// so saved items sync across macOS and iOS, falling back to the local account.
	var defaultTargetAccount: Account? {
		if let preferredID = preferredTargetAccountID,
		   let preferred = AccountManager.shared.existingAccount(accountID: preferredID),
		   preferred.isActive,
		   preferred.type == .cloudKit || preferred.type == .onMyMac {
			return preferred
		}
		if let iCloudAccount = AccountManager.shared.iCloudAccount, iCloudAccount.isActive {
			return iCloudAccount
		}
		return AccountManager.shared.defaultAccount
	}

	@discardableResult
	func saveLink(
		url: URL,
		customTitle: String? = nil,
		htmlSnapshot: String? = nil,
		policy: WebExtractionPolicy? = nil,
		account: Account? = nil
	) async throws -> Feed {
		guard let targetAccount = account ?? defaultTargetAccount else {
			throw AccountError.invalidParameter
		}

		let effectivePolicy = policy ?? defaultExtractionPreference.policy
		Self.logger.info("ReadLaterManager: extracting link \(url.absoluteString, privacy: .public)")

		let extracted: ExtractedWebArticle
		if let htmlSnapshot, !htmlSnapshot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
		   let snapshotArticle = try? webExtractor.extractFromHTML(htmlSnapshot, url: url),
		   snapshotArticle.plainText.count >= 160 {
			extracted = snapshotArticle
		} else {
			extracted = try await webExtractor.extract(url: url, policy: effectivePolicy)
		}

		let resolvedTitle: String
		if let customTitle = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !customTitle.isEmpty {
			resolvedTitle = customTitle
		} else {
			resolvedTitle = extracted.title
		}

		let finalArticle = ExtractedWebArticle(
			canonicalURL: extracted.canonicalURL,
			sourceURL: extracted.sourceURL,
			title: resolvedTitle,
			author: extracted.author,
			siteName: extracted.siteName,
			datePublished: extracted.datePublished,
			dateModified: extracted.dateModified,
			summary: extracted.summary,
			leadImageURL: extracted.leadImageURL,
			contentHTML: extracted.contentHTML,
			plainText: extracted.plainText,
			language: extracted.language
		)

		let parsedItem = finalArticle.toParsedItem(feedURL: SyntheticFeedIdentifier.defaultReadLaterFeedURL)
		let feed = try await targetAccount.ensureReadLaterFeed()
		_ = try await targetAccount.saveSyntheticItems(
			Set([parsedItem]),
			toFeedURL: SyntheticFeedIdentifier.defaultReadLaterFeedURL,
			defaultFeedName: NSLocalizedString("Read Later", comment: "Read Later feed name"),
			forceSyncIfUnchanged: true,
			markUnread: true
		)

		Self.logger.info("ReadLaterManager: saved link '\(resolvedTitle, privacy: .public)' to account \(targetAccount.nameForDisplay, privacy: .public)")
		return feed
	}

	/// Quickly saves an existing RSS or Newsletter article's content directly into Inbox (Read Later)
	/// without requiring a full re-fetch, falling back to web extraction only if the article has no body content.
	@discardableResult
	func saveArticleToInbox(
		_ article: Article,
		extractedHTML: String? = nil,
		account: Account? = nil
	) async throws -> Feed {
		guard let targetAccount = account ?? defaultTargetAccount else {
			throw AccountError.invalidParameter
		}

		let resolvedHTML: String? = {
			if let extractedHTML, !extractedHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				return extractedHTML
			}
			if let html = article.contentHTML, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				return html
			}
			return nil
		}()

		let hasTextBody = !(article.contentText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
		let hasSummary = !(article.summary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

		if resolvedHTML == nil && !hasTextBody && !hasSummary, let url = article.preferredURL {
			return try await saveLink(url: url, customTitle: article.title, account: targetAccount)
		}

		let uniqueID: String
		if let url = article.preferredURL {
			uniqueID = URLNormalizer.canonicalKey(for: url)
		} else {
			let sourcePrefix = article.isNewsletterArticle ? "newsletter" : "rss"
			uniqueID = "\(sourcePrefix)|\(article.feedID)|\(article.uniqueID)"
		}

		let parsedAuthors: Set<ParsedAuthor>?
		if let authors = article.authors, !authors.isEmpty {
			parsedAuthors = Set(authors.map {
				ParsedAuthor(name: $0.name, url: $0.url, avatarURL: $0.avatarURL, emailAddress: $0.emailAddress)
			})
		} else if let feedName = article.feed?.nameForDisplay, !feedName.isEmpty {
			parsedAuthors = Set([ParsedAuthor(name: feedName, url: article.feed?.homePageURL, avatarURL: nil, emailAddress: nil)])
		} else {
			parsedAuthors = nil
		}

		let parsedItem = ParsedItem(
			syncServiceID: nil,
			uniqueID: uniqueID,
			feedURL: SyntheticFeedIdentifier.defaultReadLaterFeedURL,
			url: article.rawLink,
			externalURL: article.rawExternalLink,
			title: article.title,
			language: nil,
			contentHTML: resolvedHTML,
			contentText: article.contentText,
			markdown: article.markdown,
			summary: article.summary,
			imageURL: article.rawImageLink,
			thumbnailURL: article.rawThumbnailLink,
			bannerImageURL: article.rawImageLink,
			datePublished: article.datePublished ?? Date(),
			dateModified: Date(),
			authors: parsedAuthors,
			tags: nil,
			attachments: nil
		)

		let feed = try await targetAccount.ensureReadLaterFeed()
		_ = try await targetAccount.saveSyntheticItems(
			Set([parsedItem]),
			toFeedURL: SyntheticFeedIdentifier.defaultReadLaterFeedURL,
			defaultFeedName: NSLocalizedString("Read Later", comment: "Read Later feed name"),
			forceSyncIfUnchanged: true,
			markUnread: true
		)

		let sourceKind = article.isNewsletterArticle ? "newsletter" : "RSS"
		Self.logger.info("ReadLaterManager: saved \(sourceKind, privacy: .public) article '\(article.title ?? uniqueID, privacy: .public)' to Inbox in account \(targetAccount.nameForDisplay, privacy: .public)")
		return feed
	}

	@discardableResult
	func importEMLFile(at fileURL: URL, account: Account? = nil) async throws -> Feed {
		guard let targetAccount = account ?? defaultTargetAccount else {
			throw AccountError.invalidParameter
		}
		let parsedItem = try emailService.importEMLFile(at: fileURL, feedURL: SyntheticFeedIdentifier.defaultNewsletterFeedURL)
		let feed = try await targetAccount.ensureNewsletterFeed()
		_ = try await targetAccount.saveSyntheticItems(
			Set([parsedItem]),
			toFeedURL: SyntheticFeedIdentifier.defaultNewsletterFeedURL,
			defaultFeedName: NSLocalizedString("Newsletters", comment: "Newsletters feed name")
		)
		return feed
	}

	private func syncFromUbiquitousStoreIfNeeded() {
		if UserDefaults.standard.string(forKey: Self.defaultExtractionModeKey) == nil,
		   let kvsRaw = NSUbiquitousKeyValueStore.default.string(forKey: Self.defaultExtractionModeKey) {
			UserDefaults.standard.set(kvsRaw, forKey: Self.defaultExtractionModeKey)
		}
	}

	@objc nonisolated private func ubiquitousStoreDidChange(_ notification: Notification) {
		Task { @MainActor in
			if let kvsRaw = NSUbiquitousKeyValueStore.default.string(forKey: Self.defaultExtractionModeKey) {
				UserDefaults.standard.set(kvsRaw, forKey: Self.defaultExtractionModeKey)
			}
		}
	}

	@objc private func accountsDidChange(_ notification: Notification) {
		Task { @MainActor [weak self] in
			await self?.migrateLocalReadLaterItemsToiCloudIfNeeded()
		}
	}

	/// When using Automatic target account selection and iCloud is active, rescues any Inbox (Read Later)
	/// articles previously saved into the local On My Mac/iPhone account (e.g. before iCloud was enabled
	/// or via an older Share Extension container list) and moves them into iCloud so they sync across devices.
	func migrateLocalReadLaterItemsToiCloudIfNeeded() async {
		guard !isMigratingLocalReadLaterItems,
			  preferredTargetAccountID == nil,
			  let iCloudAccount = AccountManager.shared.iCloudAccount,
			  iCloudAccount.isActive else {
			return
		}
		isMigratingLocalReadLaterItems = true
		defer {
			isMigratingLocalReadLaterItems = false
		}

		let localAccount = AccountManager.shared.defaultAccount
		do {
			let migratedCount = try await localAccount.migrateReadLaterArticles(to: iCloudAccount)
			if migratedCount > 0 {
				Self.logger.info("ReadLaterManager: migrated \(migratedCount, privacy: .public) local Inbox article(s) to iCloud")
			}
		} catch {
			Self.logger.error("ReadLaterManager: failed migrating local Inbox articles to iCloud: \(error.localizedDescription)")
		}
	}
}
