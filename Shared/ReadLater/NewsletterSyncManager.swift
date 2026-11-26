//
//  NewsletterSyncManager.swift
//  NetNewsWire
//

import Foundation
import os
import Account
import Articles
import Secrets
import ErrorLog
import EmailImporter

extension Notification.Name {
	static let newsletterConfigurationDidSync = Notification.Name("NewsletterConfigurationDidSyncNotification")
}

/// Manages Gmail/IMAP newsletter configuration, iCloud Keychain App Password storage,
/// incremental sync cursors, deleted-article suppression (without modifying server mail),
/// and integration with NetNewsWire's account refresh cycle.
@MainActor final class NewsletterSyncManager: NewsletterFeedRefresher {

	static let shared = NewsletterSyncManager()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "NewsletterSyncManager")
	private static let configDefaultsKey = "nnw.imapNewsletterConfig"
	private static let cursorDefaultsPrefix = "nnw.imapSyncCursor."
	private static let lastSyncDateKey = "nnw.imapLastSyncDate"
	private static let lastSyncedCountKey = "nnw.imapLastSyncedCount"
	private static let dismissedUniqueIDsKey = "nnw.imapDismissedUniqueIDs"
	private static let maxDismissedUniqueIDsCount = 500

	private let syncService = IMAPNewsletterSyncService()
	private var isSyncing = false

	private init() {}

	func start() {
		AccountManager.shared.newsletterRefresher = self
		syncFromUbiquitousStoreIfNeeded()
		migrateAppPasswordToiCloudKeychainIfNeeded()
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(ubiquitousStoreDidChange(_:)),
			name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
			object: NSUbiquitousKeyValueStore.default
		)
	}

	// MARK: - Configuration & Credentials

	var hasConfiguredMailbox: Bool {
		let config = self.config
		return config.isEnabled && config.port != 0 && retrieveAppPassword(for: config) != nil
	}

	var config: IMAPNewsletterConfig {
		get {
			if let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
			   let decoded = try? JSONDecoder().decode(IMAPNewsletterConfig.self, from: data) {
				return decoded
			}
			if let kvsData = NSUbiquitousKeyValueStore.default.data(forKey: Self.configDefaultsKey),
			   let decoded = try? JSONDecoder().decode(IMAPNewsletterConfig.self, from: kvsData) {
				UserDefaults.standard.set(kvsData, forKey: Self.configDefaultsKey)
				return decoded
			}
			return IMAPNewsletterConfig()
		}
		set {
			guard let data = try? JSONEncoder().encode(newValue) else {
				return
			}
			UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
			NSUbiquitousKeyValueStore.default.set(data, forKey: Self.configDefaultsKey)
			NotificationCenter.default.post(name: .newsletterConfigurationDidSync, object: self)
		}
	}

	var lastSyncDate: Date? {
		get { UserDefaults.standard.object(forKey: Self.lastSyncDateKey) as? Date }
		set { UserDefaults.standard.set(newValue, forKey: Self.lastSyncDateKey) }
	}

	var lastSyncedCount: Int {
		get { UserDefaults.standard.integer(forKey: Self.lastSyncedCountKey) }
		set { UserDefaults.standard.set(newValue, forKey: Self.lastSyncedCountKey) }
	}

	func saveConfiguration(_ newConfig: IMAPNewsletterConfig, appPassword: String?) throws {
		var sanitizedConfig = newConfig
		sanitizedConfig.host = IMAPInputSanitizer.sanitizeHost(newConfig.host)
		sanitizedConfig.username = IMAPInputSanitizer.sanitizeEmailAddress(newConfig.username)
		if let filter = newConfig.recipientFilter {
			let cleanedFilter = IMAPInputSanitizer.sanitizeEmailAddress(filter)
			sanitizedConfig.recipientFilter = cleanedFilter.isEmpty ? nil : cleanedFilter
		}
		let trimmedMailbox = newConfig.mailbox.trimmingCharacters(in: .whitespacesAndNewlines)
		sanitizedConfig.mailbox = trimmedMailbox.isEmpty ? "INBOX" : trimmedMailbox

		let previousConfig = self.config
		let sourceChanged = previousConfig.host != sanitizedConfig.host
			|| previousConfig.username != sanitizedConfig.username
			|| previousConfig.mailbox != sanitizedConfig.mailbox
			|| previousConfig.recipientFilter != sanitizedConfig.recipientFilter
			|| sanitizedConfig.initialSyncDays > previousConfig.initialSyncDays

		if let appPassword {
			let cleanedPassword = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
			if !cleanedPassword.isEmpty, !sanitizedConfig.username.isEmpty, !sanitizedConfig.host.isEmpty {
				let credentials = Credentials(type: .imapAppPassword, username: sanitizedConfig.username, secret: cleanedPassword)
				try CredentialsManager.storeCredentials(credentials, server: sanitizedConfig.host, synchronizable: true)
			}
		}
		self.config = sanitizedConfig

		if sourceChanged {
			resetSyncCursor(clearDismissedIDs: false)
		}
	}

	func retrieveAppPassword(for config: IMAPNewsletterConfig? = nil) -> String? {
		let cfg = config ?? self.config
		let host = IMAPInputSanitizer.sanitizeHost(cfg.host)
		let username = IMAPInputSanitizer.sanitizeEmailAddress(cfg.username)
		guard !username.isEmpty, !host.isEmpty else {
			return nil
		}
		guard let rawSecret = try? CredentialsManager.retrieveCredentials(type: .imapAppPassword, server: host, username: username, synchronizable: true)?.secret else {
			return nil
		}
		let cleaned = IMAPInputSanitizer.sanitizeAppPassword(rawSecret)
		return cleaned.isEmpty ? nil : cleaned
	}

	func removeAppPassword(for config: IMAPNewsletterConfig? = nil) {
		let cfg = config ?? self.config
		guard !cfg.username.isEmpty, !cfg.host.isEmpty else {
			return
		}
		try? CredentialsManager.removeCredentials(type: .imapAppPassword, server: cfg.host, username: cfg.username, synchronizable: true)
	}

	/// Disconnects IMAP email configuration and removes stored App Password without touching the mail server.
	func disconnectMailbox() {
		let previous = self.config
		removeAppPassword(for: previous)
		resetSyncCursor(clearDismissedIDs: false)
		self.config = IMAPNewsletterConfig()
		lastSyncDate = nil
		lastSyncedCount = 0
	}

	// MARK: - Deleted Newsletter Tracking (Reader-Only, Never Modifies Server Mail)

	/// Records newsletter `uniqueID`s that were deleted or trashed in NetNewsWire so subsequent syncs
	/// across devices do not re-import them, while leaving the emails untouched on the IMAP server.
	func recordDeletedNewsletterUniqueIDs(_ uniqueIDs: [String]) {
		guard !uniqueIDs.isEmpty else {
			return
		}
		var list = dismissedUniqueIDsList
		var existing = Set(list)
		for uniqueID in uniqueIDs where !uniqueID.isEmpty {
			if existing.insert(uniqueID).inserted {
				list.append(uniqueID)
			}
		}
		if list.count > Self.maxDismissedUniqueIDsCount {
			list = Array(list.suffix(Self.maxDismissedUniqueIDsCount))
		}
		dismissedUniqueIDsList = list
	}

	/// Removes `uniqueID`s from the suppressed list when a trashed newsletter is restored.
	func unrecordDeletedNewsletterUniqueIDs(_ uniqueIDs: [String]) {
		guard !uniqueIDs.isEmpty else {
			return
		}
		let toRemove = Set(uniqueIDs)
		dismissedUniqueIDsList = dismissedUniqueIDsList.filter { !toRemove.contains($0) }
	}

	private var dismissedUniqueIDsList: [String] {
		get {
			if let stored = UserDefaults.standard.stringArray(forKey: Self.dismissedUniqueIDsKey) {
				return stored
			}
			if let kvs = NSUbiquitousKeyValueStore.default.array(forKey: Self.dismissedUniqueIDsKey) as? [String] {
				UserDefaults.standard.set(kvs, forKey: Self.dismissedUniqueIDsKey)
				return kvs
			}
			return []
		}
		set {
			UserDefaults.standard.set(newValue, forKey: Self.dismissedUniqueIDsKey)
			NSUbiquitousKeyValueStore.default.set(newValue, forKey: Self.dismissedUniqueIDsKey)
		}
	}

	// MARK: - Connection Test & Manual Sync

	func testConnection(config: IMAPNewsletterConfig, appPassword: String) async throws -> [String] {
		try await syncService.testConnection(config: config, password: appPassword)
	}

	@discardableResult
	func syncNow(account: Account? = nil) async throws -> Int {
		guard let targetAccount = account ?? ReadLaterManager.shared.defaultTargetAccount else {
			throw AccountError.invalidParameter
		}
		let currentConfig = self.config
		guard currentConfig.isEnabled else {
			return 0
		}
		guard let password = retrieveAppPassword(for: currentConfig), !password.isEmpty else {
			throw EmailImportError.invalidConfiguration("Missing IMAP App Password in Keychain.")
		}

		return try await performSync(for: targetAccount, config: currentConfig, password: password)
	}

	// MARK: - NewsletterFeedRefresher

	func refreshNewsletterFeed(for account: Account) async {
		let currentConfig = self.config
		guard currentConfig.isEnabled, currentConfig.autoSyncOnRefresh else {
			return
		}
		// Avoid duplicating IMAP sync across both Local and iCloud accounts if both exist;
		// bind IMAP refresh to the active preferred account.
		if let preferred = ReadLaterManager.shared.defaultTargetAccount, preferred !== account {
			return
		}
		guard let password = retrieveAppPassword(for: currentConfig), !password.isEmpty else {
			Self.logger.debug("NewsletterSyncManager: skipping refresh — missing app password")
			return
		}

		do {
			let count = try await performSync(for: account, config: currentConfig, password: password)
			Self.logger.info("NewsletterSyncManager: synced \(count, privacy: .public) newsletter messages")
		} catch {
			Self.logger.error("NewsletterSyncManager: refresh error: \(error.localizedDescription, privacy: .public)")
			let userInfo = ErrorLogUserInfoKey.userInfo(
				sourceName: "Newsletters (IMAP)",
				sourceID: account.type.rawValue,
				operation: "Syncing Newsletters",
				errorMessage: error.localizedDescription,
				fileName: #fileID,
				functionName: #function,
				lineNumber: #line
			)
			NotificationCenter.default.post(name: .appDidEncounterError, object: self, userInfo: userInfo)
		}
	}

	// MARK: - Cursor Management

	func resetSyncCursor(for account: Account? = nil, clearDismissedIDs: Bool = true) {
		if clearDismissedIDs {
			dismissedUniqueIDsList = []
		}
		guard let targetAccount = account ?? ReadLaterManager.shared.defaultTargetAccount else {
			return
		}
		UserDefaults.standard.removeObject(forKey: cursorKey(accountID: targetAccount.accountID, mailbox: config.mailbox))
	}

	private func performSync(for account: Account, config: IMAPNewsletterConfig, password: String) async throws -> Int {
		guard !isSyncing else {
			return 0
		}
		isSyncing = true
		defer {
			isSyncing = false
		}

		let key = cursorKey(accountID: account.accountID, mailbox: config.mailbox)
		let existingCursor: IMAPSyncCursor?
		if let data = UserDefaults.standard.data(forKey: key) {
			existingCursor = try? JSONDecoder().decode(IMAPSyncCursor.self, from: data)
		} else {
			existingCursor = nil
		}

		let result = try await syncService.sync(
			config: config,
			password: password,
			cursor: existingCursor,
			feedURL: SyntheticFeedIdentifier.defaultNewsletterFeedURL
		)

		if let encoded = try? JSONEncoder().encode(result.cursor) {
			UserDefaults.standard.set(encoded, forKey: key)
		}

		// Filter out newsletter messages the user already deleted/trashed in NetNewsWire
		// (without affecting the original emails on the server).
		let dismissed = Set(dismissedUniqueIDsList)
		let itemsToSave = result.items.filter { !dismissed.contains($0.uniqueID) }

		if !itemsToSave.isEmpty {
			_ = try await account.saveSyntheticItems(
				itemsToSave,
				toFeedURL: SyntheticFeedIdentifier.defaultNewsletterFeedURL,
				defaultFeedName: NSLocalizedString("Newsletters", comment: "Newsletters feed name")
			)
		} else {
			_ = try await account.ensureNewsletterFeed()
		}

		lastSyncDate = Date()
		lastSyncedCount = itemsToSave.count
		return itemsToSave.count
	}

	private func cursorKey(accountID: String, mailbox: String) -> String {
		"\(Self.cursorDefaultsPrefix)\(accountID).\(mailbox)"
	}

	private func migrateAppPasswordToiCloudKeychainIfNeeded() {
		let currentConfig = self.config
		guard !currentConfig.username.isEmpty, !currentConfig.host.isEmpty else {
			return
		}
		// Calling retrieveAppPassword triggers transparent migration from legacy local Keychain to iCloud Keychain.
		_ = retrieveAppPassword(for: currentConfig)
	}

	private func syncFromUbiquitousStoreIfNeeded() {
		if UserDefaults.standard.data(forKey: Self.configDefaultsKey) == nil,
		   let kvsData = NSUbiquitousKeyValueStore.default.data(forKey: Self.configDefaultsKey) {
			UserDefaults.standard.set(kvsData, forKey: Self.configDefaultsKey)
		}
		if UserDefaults.standard.stringArray(forKey: Self.dismissedUniqueIDsKey) == nil,
		   let kvsDismissed = NSUbiquitousKeyValueStore.default.array(forKey: Self.dismissedUniqueIDsKey) as? [String] {
			UserDefaults.standard.set(kvsDismissed, forKey: Self.dismissedUniqueIDsKey)
		}
	}

	@objc nonisolated private func ubiquitousStoreDidChange(_ notification: Notification) {
		Task { @MainActor in
			var didUpdateConfig = false
			if let kvsData = NSUbiquitousKeyValueStore.default.data(forKey: Self.configDefaultsKey) {
				UserDefaults.standard.set(kvsData, forKey: Self.configDefaultsKey)
				didUpdateConfig = true
			}
			if let kvsDismissed = NSUbiquitousKeyValueStore.default.array(forKey: Self.dismissedUniqueIDsKey) as? [String] {
				UserDefaults.standard.set(kvsDismissed, forKey: Self.dismissedUniqueIDsKey)
			}
			if didUpdateConfig {
				NotificationCenter.default.post(name: .newsletterConfigurationDidSync, object: self)
			}
		}
	}
}
