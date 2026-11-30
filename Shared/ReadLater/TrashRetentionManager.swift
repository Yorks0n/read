//
//  TrashRetentionManager.swift
//  NetNewsWire
//

import Foundation
import os
import Account
import Articles

public enum TrashRetentionPeriod: Int, CaseIterable, Identifiable, Codable, Sendable {
	case days7 = 7
	case days14 = 14
	case days30 = 30
	case days90 = 90
	case never = 0

	public var id: Int { rawValue }

	public var displayName: String {
		switch self {
		case .days7:
			return NSLocalizedString("7 Days", comment: "Trash retention 7 days")
		case .days14:
			return NSLocalizedString("14 Days", comment: "Trash retention 14 days")
		case .days30:
			return NSLocalizedString("30 Days", comment: "Trash retention 30 days")
		case .days90:
			return NSLocalizedString("90 Days", comment: "Trash retention 90 days")
		case .never:
			return NSLocalizedString("Never", comment: "Trash retention never")
		}
	}
}

/// Coordinates Trash operations (move, restore, permanent delete, empty) and automatic expiration purging
/// across both local SQLite storage and iCloud CloudKit records.
@MainActor final class TrashRetentionManager {

	static let shared = TrashRetentionManager()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "TrashRetentionManager")
	private static let retentionDaysDefaultsKey = "nnw.trashRetentionDays"

	private init() {}

	var retentionPeriod: TrashRetentionPeriod {
		get {
			if UserDefaults.standard.object(forKey: Self.retentionDaysDefaultsKey) != nil {
				let raw = UserDefaults.standard.integer(forKey: Self.retentionDaysDefaultsKey)
				return TrashRetentionPeriod(rawValue: raw) ?? .days30
			}
			if NSUbiquitousKeyValueStore.default.object(forKey: Self.retentionDaysDefaultsKey) != nil {
				let raw = Int(NSUbiquitousKeyValueStore.default.longLong(forKey: Self.retentionDaysDefaultsKey))
				let period = TrashRetentionPeriod(rawValue: raw) ?? .days30
				UserDefaults.standard.set(period.rawValue, forKey: Self.retentionDaysDefaultsKey)
				return period
			}
			return .days30
		}
		set {
			UserDefaults.standard.set(newValue.rawValue, forKey: Self.retentionDaysDefaultsKey)
			NSUbiquitousKeyValueStore.default.set(Int64(newValue.rawValue), forKey: Self.retentionDaysDefaultsKey)
		}
	}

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
			selector: #selector(accountRefreshDidFinish(_:)),
			name: .AccountRefreshDidFinish,
			object: nil
		)

		Task { @MainActor in
			_ = await purgeExpiredTrashAcrossAllAccounts()
		}
	}

	func moveToTrash(_ articles: [Article]) async throws {
		let movable = articles.filter(\.canMoveToTrash)
		let newsletterUniqueIDs = movable.filter(\.isNewsletterArticle).map(\.uniqueID)
		if !newsletterUniqueIDs.isEmpty {
			// Record deleted newsletter IDs locally/iCloud only; never touches emails on the IMAP server.
			NewsletterSyncManager.shared.recordDeletedNewsletterUniqueIDs(newsletterUniqueIDs)
		}

		let grouped = Dictionary(grouping: movable, by: \.accountID)
		for (accountID, group) in grouped {
			guard let account = AccountManager.shared.existingAccount(accountID: accountID) else {
				continue
			}
			try await account.moveSyntheticArticlesToTrash(group)
			for article in group where article.status.starred {
				ArchiveStorage.shared.removeArchivedContent(accountID: article.accountID, articleID: article.articleID)
			}
		}
	}

	func restoreFromTrash(_ articles: [Article]) async throws {
		let trashed = articles.filter(\.isTrashedArticle)
		let restoredNewsletterUniqueIDs = trashed.compactMap { article -> String? in
			guard let parsed = SyntheticFeedIdentifier.parseTrashUniqueID(article.uniqueID),
				  SyntheticFeedIdentifier.isNewsletterFeedID(parsed.originalFeedID) else {
				return nil
			}
			return parsed.originalUniqueID
		}
		if !restoredNewsletterUniqueIDs.isEmpty {
			NewsletterSyncManager.shared.unrecordDeletedNewsletterUniqueIDs(restoredNewsletterUniqueIDs)
		}

		let grouped = Dictionary(grouping: trashed, by: \.accountID)
		for (accountID, group) in grouped {
			guard let account = AccountManager.shared.existingAccount(accountID: accountID) else {
				continue
			}
			try await account.restoreTrashedArticles(group)
		}
	}

	func deletePermanently(_ articles: [Article]) async throws {
		let synthetic = articles.filter(\.isSyntheticContent)
		var newsletterUniqueIDs = [String]()
		for article in synthetic {
			if article.isNewsletterArticle {
				newsletterUniqueIDs.append(article.uniqueID)
			} else if article.isTrashedArticle,
					  let parsed = SyntheticFeedIdentifier.parseTrashUniqueID(article.uniqueID),
					  SyntheticFeedIdentifier.isNewsletterFeedID(parsed.originalFeedID) {
				newsletterUniqueIDs.append(parsed.originalUniqueID)
			}
		}
		if !newsletterUniqueIDs.isEmpty {
			// Ensure permanently deleted newsletters are not re-fetched; server mail stays untouched.
			NewsletterSyncManager.shared.recordDeletedNewsletterUniqueIDs(newsletterUniqueIDs)
		}

		let grouped = Dictionary(grouping: synthetic, by: \.accountID)
		for (accountID, group) in grouped {
			guard let account = AccountManager.shared.existingAccount(accountID: accountID) else {
				continue
			}
			try await account.deleteSyntheticArticles(articleIDs: Set(group.map(\.articleID)))
			for article in group where article.status.starred {
				ArchiveStorage.shared.removeArchivedContent(accountID: article.accountID, articleID: article.articleID)
			}
		}
	}

	@discardableResult
	func emptyTrash(for account: Account? = nil) async throws -> Int {
		let targets: [Account]
		if let account {
			targets = [account]
		} else {
			targets = AccountManager.shared.activeAccounts.filter { $0.type == .cloudKit || $0.type == .onMyMac }
		}
		var total = 0
		for target in targets {
			total += try await target.emptyTrash()
		}
		return total
	}

	@discardableResult
	func purgeExpiredTrashAcrossAllAccounts() async -> Int {
		let period = retentionPeriod
		guard period != .never else {
			return 0
		}

		var totalPurged = 0
		let accounts = AccountManager.shared.activeAccounts.filter { $0.type == .cloudKit || $0.type == .onMyMac }
		for account in accounts {
			do {
				let count = try await account.purgeExpiredTrashArticles(olderThanDays: period.rawValue)
				totalPurged += count
			} catch {
				Self.logger.error("TrashRetentionManager: purge error for \(account.nameForDisplay, privacy: .public): \(error.localizedDescription, privacy: .public)")
			}
		}

		if totalPurged > 0 {
			Self.logger.info("TrashRetentionManager: purged \(totalPurged, privacy: .public) expired trashed articles from local store and iCloud")
		}
		return totalPurged
	}

	private func syncFromUbiquitousStoreIfNeeded() {
		if UserDefaults.standard.object(forKey: Self.retentionDaysDefaultsKey) == nil,
		   NSUbiquitousKeyValueStore.default.object(forKey: Self.retentionDaysDefaultsKey) != nil {
			let raw = Int(NSUbiquitousKeyValueStore.default.longLong(forKey: Self.retentionDaysDefaultsKey))
			UserDefaults.standard.set(raw, forKey: Self.retentionDaysDefaultsKey)
		}
	}

	@objc nonisolated private func ubiquitousStoreDidChange(_ notification: Notification) {
		Task { @MainActor in
			if NSUbiquitousKeyValueStore.default.object(forKey: Self.retentionDaysDefaultsKey) != nil {
				let raw = Int(NSUbiquitousKeyValueStore.default.longLong(forKey: Self.retentionDaysDefaultsKey))
				UserDefaults.standard.set(raw, forKey: Self.retentionDaysDefaultsKey)
			}
		}
	}

	@objc private func accountRefreshDidFinish(_ notification: Notification) {
		Task { @MainActor in
			_ = await purgeExpiredTrashAcrossAllAccounts()
		}
	}
}
