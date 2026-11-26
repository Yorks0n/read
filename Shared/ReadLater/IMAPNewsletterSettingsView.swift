//
//  IMAPNewsletterSettingsView.swift
//  NetNewsWire
//

import SwiftUI
import Account
import EmailImporter

/// Cross-platform (macOS + iOS) SwiftUI settings screen for Read Later preferences,
/// local Gmail/IMAP newsletter ingestion, and Trash expiration.
struct IMAPNewsletterSettingsView: View {

	fileprivate struct ActionFeedback {
		let message: String
		let isError: Bool
	}

	private static let automaticAccountTag = "__automatic__"
	private static let maxMessagesChoices = [25, 50, 100, 200]

	// Read Later Preferences
	@State private var selectedTargetAccountID: String
	@State private var defaultExtractionMode: ReadLaterExtractionPreference
	@State private var autoFillClipboardURL: Bool

	// IMAP Mail Preferences
	@State private var isEnabled: Bool
	@State private var selectedPreset: IMAPServerPreset
	@State private var host: String
	@State private var portText: String
	@State private var username: String
	@State private var appPassword: String
	@State private var recipientFilter: String
	@State private var mailbox: String
	@State private var syncPeriod: IMAPSyncPeriod
	@State private var maxMessagesPerSync: Int
	@State private var autoSyncOnRefresh: Bool
	@State private var markAsReadOnServer: Bool
	@State private var lastSyncDate: Date?
	@State private var lastSyncedCount: Int

	@State private var availableMailboxes: [String] = []
	@State private var trashRetentionPeriod: TrashRetentionPeriod
	@State private var isTesting = false
	@State private var isSyncing = false
	@State private var isProcessingTrash = false
	@State private var isConfirmingEmptyTrash = false
	@State private var isReloadingFromStore = false
	@State private var saveFeedback: ActionFeedback?
	@State private var testFeedback: ActionFeedback?
	@State private var syncFeedback: ActionFeedback?
	@State private var statusMessage: String?
	@State private var errorMessage: String?

	private var eligibleAccounts: [Account] {
		ReadLaterManager.shared.eligibleAccounts
	}

	init() {
		let readLater = ReadLaterManager.shared
		_selectedTargetAccountID = State(initialValue: readLater.preferredTargetAccountID ?? Self.automaticAccountTag)
		_defaultExtractionMode = State(initialValue: readLater.defaultExtractionPreference)
		_autoFillClipboardURL = State(initialValue: readLater.autoFillClipboardURL)

		let cfg = NewsletterSyncManager.shared.config
		_isEnabled = State(initialValue: cfg.isEnabled)
		_selectedPreset = State(initialValue: IMAPServerPreset.matching(host: cfg.host, port: cfg.port))
		_host = State(initialValue: cfg.host)
		_portText = State(initialValue: String(cfg.port))
		_username = State(initialValue: cfg.username)
		_recipientFilter = State(initialValue: cfg.recipientFilter ?? "")
		_mailbox = State(initialValue: cfg.mailbox)
		_syncPeriod = State(initialValue: cfg.syncPeriod)
		_maxMessagesPerSync = State(initialValue: Self.maxMessagesChoices.contains(cfg.maxMessagesPerSync) ? cfg.maxMessagesPerSync : 50)
		_autoSyncOnRefresh = State(initialValue: cfg.autoSyncOnRefresh)
		_markAsReadOnServer = State(initialValue: cfg.markAsReadOnServer)
		_appPassword = State(initialValue: NewsletterSyncManager.shared.retrieveAppPassword(for: cfg) ?? "")
		_lastSyncDate = State(initialValue: NewsletterSyncManager.shared.lastSyncDate)
		_lastSyncedCount = State(initialValue: NewsletterSyncManager.shared.lastSyncedCount)
		_trashRetentionPeriod = State(initialValue: TrashRetentionManager.shared.retentionPeriod)
	}

	var body: some View {
		Form {
			// MARK: - Read Later Section
			Section {
				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Default Account", comment: "Read later target account picker"),
					selection: $selectedTargetAccountID,
					options: [
						.init(value: Self.automaticAccountTag, title: NSLocalizedString("Automatic (Prefer iCloud)", comment: "Automatic target account"))
					] + eligibleAccounts.enumerated().map { idx, account in
						.init(value: account.accountID, title: account.nameForDisplay, isSeparatorBefore: idx == 0)
					}
				)
				.onChange(of: selectedTargetAccountID) { _, newValue in
					ReadLaterManager.shared.preferredTargetAccountID = (newValue == Self.automaticAccountTag) ? nil : newValue
					statusMessage = NSLocalizedString("Read Later account preference saved.", comment: "Read later account saved")
				}

				RillinkSettingsDropdown(
					label: NSLocalizedString("Default Extraction Mode", comment: "Read later extraction mode picker"),
					selection: $defaultExtractionMode,
					options: ReadLaterExtractionPreference.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: defaultExtractionMode) { _, newValue in
					ReadLaterManager.shared.defaultExtractionPreference = newValue
					statusMessage = NSLocalizedString("Default extraction mode updated and synced via iCloud.", comment: "Extraction mode saved")
				}
				#else
				Picker(NSLocalizedString("Default Account", comment: "Read later target account picker"), selection: $selectedTargetAccountID) {
					Text(NSLocalizedString("Automatic (Prefer iCloud)", comment: "Automatic target account")).tag(Self.automaticAccountTag)
					ForEach(eligibleAccounts, id: \.accountID) { account in
						Text(account.nameForDisplay).tag(account.accountID)
					}
				}
				.onChange(of: selectedTargetAccountID) { _, newValue in
					ReadLaterManager.shared.preferredTargetAccountID = (newValue == Self.automaticAccountTag) ? nil : newValue
					statusMessage = NSLocalizedString("Read Later account preference saved.", comment: "Read later account saved")
				}

				Picker(NSLocalizedString("Default Extraction Mode", comment: "Read later extraction mode picker"), selection: $defaultExtractionMode) {
					ForEach(ReadLaterExtractionPreference.allCases) { mode in
						Text(mode.displayName).tag(mode)
					}
				}
				.onChange(of: defaultExtractionMode) { _, newValue in
					ReadLaterManager.shared.defaultExtractionPreference = newValue
					statusMessage = NSLocalizedString("Default extraction mode updated and synced via iCloud.", comment: "Extraction mode saved")
				}
				#endif

				Toggle(NSLocalizedString("Auto-Fill URL from Clipboard", comment: "Clipboard auto fill toggle"), isOn: $autoFillClipboardURL)
					.onChange(of: autoFillClipboardURL) { _, newValue in
						ReadLaterManager.shared.autoFillClipboardURL = newValue
					}
			} header: {
				Text(NSLocalizedString("Read Later", comment: "Read Later settings section"))
			} footer: {
				Text(NSLocalizedString("Saved web pages are extracted locally on-device into your Read Later feed and synced across devices when using iCloud.", comment: "Read Later settings footer"))
			}

			// MARK: - Email Newsletters (IMAP) Toggle & Account
			Section {
				Toggle(NSLocalizedString("Enable Email Newsletters (IMAP)", comment: "Enable IMAP toggle"), isOn: $isEnabled)
					.onChange(of: isEnabled) { _, _ in
						persistConfigSilently()
					}

				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Mail Provider Preset", comment: "IMAP provider preset picker"),
					selection: $selectedPreset,
					options: IMAPServerPreset.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: selectedPreset) { _, preset in
					if let presetHost = preset.host {
						host = presetHost
						portText = String(preset.port)
					}
				}
				#else
				Picker(NSLocalizedString("Mail Provider Preset", comment: "IMAP provider preset picker"), selection: $selectedPreset) {
					ForEach(IMAPServerPreset.allCases) { preset in
						Text(preset.displayName).tag(preset)
					}
				}
				.onChange(of: selectedPreset) { _, preset in
					if let presetHost = preset.host {
						host = presetHost
						portText = String(preset.port)
					}
				}
				#endif

				TextField(NSLocalizedString("IMAP Server", comment: "IMAP host"), text: $host)
					#if os(iOS)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					#endif
					.onChange(of: host) { _, newValue in
						let sanitized = IMAPInputSanitizer.sanitizeHost(newValue)
						if sanitized != newValue {
							host = sanitized
						}
					}
				TextField(NSLocalizedString("Port", comment: "IMAP port"), text: $portText)
					#if os(iOS)
					.keyboardType(.numberPad)
					#endif
					.onChange(of: portText) { _, newValue in
						let digitsOnly = newValue.filter(\.isNumber)
						if digitsOnly != newValue {
							portText = digitsOnly
						}
					}
				TextField(NSLocalizedString("Email Address (e.g. you@gmail.com)", comment: "IMAP username"), text: $username)
					#if os(iOS)
					.textContentType(.emailAddress)
					.keyboardType(.emailAddress)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					#endif
					.onChange(of: username) { _, newValue in
						let sanitized = IMAPInputSanitizer.sanitizeEmailAddress(newValue)
						if sanitized != newValue {
							username = sanitized
						}
					}
				SecureField(NSLocalizedString("App Password", comment: "IMAP password"), text: $appPassword)
					.onChange(of: appPassword) { _, newValue in
						let sanitized = IMAPInputSanitizer.sanitizeAppPassword(newValue)
						if sanitized != newValue {
							appPassword = sanitized
						}
					}
			} header: {
				Text(NSLocalizedString("Email Newsletters (IMAP)", comment: "IMAP account section"))
			} footer: {
				Text(NSLocalizedString("Pulls newsletters locally via IMAP into a unified Newsletters feed and syncs articles across your devices with iCloud. Configuration syncs via iCloud and your App Password syncs securely via iCloud Keychain when enabled. Spaces, tabs, and line breaks pasted into Email Address or App Password are automatically stripped.", comment: "IMAP footer"))
			}

			// MARK: - Filter & Sync Period
			Section {
				TextField(NSLocalizedString("Recipient Filter (e.g. you+sub@gmail.com)", comment: "Recipient filter"), text: $recipientFilter)
					#if os(iOS)
					.keyboardType(.emailAddress)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					#endif
					.onChange(of: recipientFilter) { _, newValue in
						let sanitized = IMAPInputSanitizer.sanitizeEmailAddress(newValue)
						if sanitized != newValue {
							recipientFilter = sanitized
						}
					}
				TextField(NSLocalizedString("Mailbox / Gmail Label", comment: "Mailbox name"), text: $mailbox)
					#if os(iOS)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					#endif

				if !availableMailboxes.isEmpty {
					#if os(macOS)
					RillinkSettingsDropdown(
						label: NSLocalizedString("Choose Mailbox", comment: "Mailbox picker"),
						selection: $mailbox,
						options: availableMailboxes.map { .init(value: $0, title: $0) }
					)
					#else
					Picker(NSLocalizedString("Choose Mailbox", comment: "Mailbox picker"), selection: $mailbox) {
						ForEach(availableMailboxes, id: \.self) { name in
							Text(name).tag(name)
						}
					}
					#endif
				}

				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Sync Period", comment: "IMAP sync period picker"),
					selection: $syncPeriod,
					options: IMAPSyncPeriod.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: syncPeriod) { _, _ in
					persistConfigSilently()
				}

				RillinkSettingsDropdown(
					label: NSLocalizedString("Max Messages per Sync", comment: "IMAP max messages picker"),
					selection: $maxMessagesPerSync,
					options: Self.maxMessagesChoices.map { .init(value: $0, title: "\($0)") }
				)
				.onChange(of: maxMessagesPerSync) { _, _ in
					persistConfigSilently()
				}
				#else
				Picker(NSLocalizedString("Sync Period", comment: "IMAP sync period picker"), selection: $syncPeriod) {
					ForEach(IMAPSyncPeriod.allCases) { period in
						Text(period.displayName).tag(period)
					}
				}
				.onChange(of: syncPeriod) { _, _ in
					persistConfigSilently()
				}

				Picker(NSLocalizedString("Max Messages per Sync", comment: "IMAP max messages picker"), selection: $maxMessagesPerSync) {
					ForEach(Self.maxMessagesChoices, id: \.self) { count in
						Text("\(count)").tag(count)
					}
				}
				.onChange(of: maxMessagesPerSync) { _, _ in
					persistConfigSilently()
				}
				#endif

				Toggle(NSLocalizedString("Auto-Sync When Refreshing Feeds", comment: "Auto sync newsletters toggle"), isOn: $autoSyncOnRefresh)
					.onChange(of: autoSyncOnRefresh) { _, _ in
						persistConfigSilently()
					}

				Toggle(NSLocalizedString("Mark Fetched Emails as Read on Server", comment: "Mark as read toggle"), isOn: $markAsReadOnServer)
					.onChange(of: markAsReadOnServer) { _, _ in
						persistConfigSilently()
					}
			} header: {
				Text(NSLocalizedString("Mail Filter & Sync Options", comment: "Filter section"))
			} footer: {
				Text(NSLocalizedString("Only emails received within the selected sync period are imported. Deleting or trashing newsletter articles in Rillink never deletes or modifies emails on your mail server.", comment: "Mail sync period & read-only deletion footer"))
			}

			// MARK: - Mail Actions
			Section {
				HStack {
					Text(NSLocalizedString("Last Sync", comment: "Last mail sync row"))
					Spacer()
					if let lastSyncDate {
						Text(lastSyncDate, format: .dateTime.year().month().day().hour().minute())
							.foregroundStyle(.secondary)
					} else {
						Text(NSLocalizedString("Never", comment: "Never synced"))
							.foregroundStyle(.secondary)
					}
				}

				HStack(spacing: 12) {
					Button {
						saveSettings()
					} label: {
						Label(NSLocalizedString("Save Configuration", comment: "Save IMAP config"), systemImage: "checkmark.circle")
					}
					#if os(iOS)
					.buttonStyle(.borderless)
					#endif
					Spacer(minLength: 8)
					actionFeedbackView(saveFeedback)
				}

				HStack(spacing: 12) {
					Button {
						testConnection()
					} label: {
						Label(NSLocalizedString("Test Connection & Load Labels", comment: "Test IMAP connection"), systemImage: "antenna.radiowaves.left.and.right")
					}
					#if os(iOS)
					.buttonStyle(.borderless)
					#endif
					.disabled(isTesting || username.isEmpty || appPassword.isEmpty)
					Spacer(minLength: 8)
					actionFeedbackView(testFeedback, isLoading: isTesting)
				}

				HStack(spacing: 12) {
					Button {
						syncNow()
					} label: {
						Label(NSLocalizedString("Sync Newsletters Now", comment: "Sync now"), systemImage: "arrow.clockwise")
					}
					#if os(iOS)
					.buttonStyle(.borderless)
					#endif
					.disabled(isSyncing || !isEnabled || username.isEmpty || appPassword.isEmpty)
					Spacer(minLength: 8)
					actionFeedbackView(syncFeedback, isLoading: isSyncing)
				}

				if isEnabled || !username.isEmpty {
					Button(role: .destructive) {
						NewsletterSyncManager.shared.disconnectMailbox()
						isEnabled = false
						username = ""
						appPassword = ""
						recipientFilter = ""
						mailbox = "INBOX"
						lastSyncDate = nil
						lastSyncedCount = 0
						availableMailboxes = []
						statusMessage = NSLocalizedString("Mailbox removed. The Newsletter section has been hidden without modifying emails on your server.", comment: "Mailbox removed status")
					} label: {
						Label(NSLocalizedString("Remove Connected Mailbox", comment: "Remove mailbox button"), systemImage: "envelope.badge.minus")
					}
					#if os(iOS)
					.buttonStyle(.borderless)
					#endif
				}
			} header: {
				Text(NSLocalizedString("Mail Actions", comment: "IMAP actions section"))
			}

			// MARK: - Trash & Expiration
			Section {
				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Auto-Delete Trash After", comment: "Trash retention picker"),
					selection: $trashRetentionPeriod,
					options: TrashRetentionPeriod.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: trashRetentionPeriod) { _, newValue in
					TrashRetentionManager.shared.retentionPeriod = newValue
					statusMessage = NSLocalizedString("Trash expiration updated and synced via iCloud.", comment: "Trash retention saved")
				}
				#else
				Picker(NSLocalizedString("Auto-Delete Trash After", comment: "Trash retention picker"), selection: $trashRetentionPeriod) {
					ForEach(TrashRetentionPeriod.allCases) { period in
						Text(period.displayName).tag(period)
					}
				}
				.onChange(of: trashRetentionPeriod) { _, newValue in
					TrashRetentionManager.shared.retentionPeriod = newValue
					statusMessage = NSLocalizedString("Trash expiration updated and synced via iCloud.", comment: "Trash retention saved")
				}
				#endif

				Button {
					purgeExpiredTrashNow()
				} label: {
					HStack {
						Label(NSLocalizedString("Purge Expired Trash Now", comment: "Purge expired trash"), systemImage: "clock.arrow.circlepath")
						if isProcessingTrash {
							Spacer()
							ProgressView()
								.controlSize(.small)
						}
					}
				}
				.disabled(isProcessingTrash)

				Button(role: .destructive) {
					isConfirmingEmptyTrash = true
				} label: {
					Label(NSLocalizedString("Empty Trash Now…", comment: "Empty trash now"), systemImage: "trash.slash")
				}
				.disabled(isProcessingTrash)
			} header: {
				Text(NSLocalizedString("Trash & Expiration", comment: "Trash settings section"))
			} footer: {
				Text(NSLocalizedString("Deleted Read Later and Newsletter articles move to Trash first. Once expired, articles are permanently deleted from this device and iCloud without affecting any emails on your mail server.", comment: "Trash retention footer"))
			}

			if let statusMessage {
				Section {
					Text(statusMessage)
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
			}

			if let errorMessage {
				Section {
					Text(errorMessage)
						.font(.footnote)
						.foregroundStyle(.red)
				}
			}
		}
		#if os(macOS)
		.formStyle(.grouped)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		#else
		.navigationTitle(NSLocalizedString("Read Later & Mail", comment: "Read Later & Mail settings title"))
		.navigationBarTitleDisplayMode(.inline)
		#endif
		.alert(NSLocalizedString("Empty Trash?", comment: "Empty Trash alert title"), isPresented: $isConfirmingEmptyTrash) {
			Button(NSLocalizedString("Empty Trash", comment: "Empty Trash button"), role: .destructive) {
				emptyTrashNow()
			}
			Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
		} message: {
			Text(NSLocalizedString("All articles in Trash will be permanently deleted from this device and iCloud. Emails on your mail server will not be affected.", comment: "Empty Trash alert message"))
		}
		.onAppear {
			NewsletterSyncManager.shared.syncConfigurationWithiCloud()
			let cfg = NewsletterSyncManager.shared.config
			if username.isEmpty && !cfg.username.isEmpty {
				reloadNewsletterConfigFromStore()
			} else if appPassword.isEmpty, let syncedPassword = NewsletterSyncManager.shared.retrieveAppPassword(for: cfg) {
				appPassword = syncedPassword
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: .newsletterConfigurationDidSync)) { _ in
			reloadNewsletterConfigFromStore()
		}
	}
}

private extension IMAPNewsletterSettingsView {

	@ViewBuilder
	func actionFeedbackView(_ feedback: ActionFeedback?, isLoading: Bool = false) -> some View {
		if isLoading {
			ProgressView()
				.controlSize(.small)
		} else if let feedback {
			HStack(spacing: 4) {
				Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
					.font(.footnote)
				Text(feedback.message)
					.font(.footnote)
					.lineLimit(2)
					.multilineTextAlignment(.trailing)
			}
			.foregroundStyle(feedback.isError ? .red : .green)
			.help(feedback.message)
		}
	}

	func reloadNewsletterConfigFromStore() {
		isReloadingFromStore = true
		let cfg = NewsletterSyncManager.shared.config
		isEnabled = cfg.isEnabled
		selectedPreset = IMAPServerPreset.matching(host: cfg.host, port: cfg.port)
		host = cfg.host
		portText = String(cfg.port)
		username = cfg.username
		recipientFilter = cfg.recipientFilter ?? ""
		mailbox = cfg.mailbox
		syncPeriod = cfg.syncPeriod
		maxMessagesPerSync = Self.maxMessagesChoices.contains(cfg.maxMessagesPerSync) ? cfg.maxMessagesPerSync : 50
		autoSyncOnRefresh = cfg.autoSyncOnRefresh
		markAsReadOnServer = cfg.markAsReadOnServer
		if let syncedPassword = NewsletterSyncManager.shared.retrieveAppPassword(for: cfg) {
			appPassword = syncedPassword
		}
		DispatchQueue.main.async {
			isReloadingFromStore = false
		}
	}

	func buildConfig() -> IMAPNewsletterConfig {
		let parsedPort = UInt16(portText.filter(\.isNumber)) ?? 993
		let cleanedHost = IMAPInputSanitizer.sanitizeHost(host)
		let cleanedUsername = IMAPInputSanitizer.sanitizeEmailAddress(username)
		let cleanedFilter = IMAPInputSanitizer.sanitizeEmailAddress(recipientFilter)
		let trimmedMailbox = mailbox.trimmingCharacters(in: .whitespacesAndNewlines)
		return IMAPNewsletterConfig(
			isEnabled: isEnabled,
			host: cleanedHost,
			port: parsedPort,
			username: cleanedUsername,
			recipientFilter: cleanedFilter.isEmpty ? nil : cleanedFilter,
			mailbox: trimmedMailbox.isEmpty ? "INBOX" : trimmedMailbox,
			initialSyncDays: syncPeriod.rawValue,
			maxMessagesPerSync: maxMessagesPerSync,
			markAsReadOnServer: markAsReadOnServer,
			autoSyncOnRefresh: autoSyncOnRefresh
		)
	}

	func persistConfigSilently() {
		guard !isReloadingFromStore else {
			return
		}
		let cfg = buildConfig()
		guard cfg != NewsletterSyncManager.shared.config else {
			return
		}
		let cleanedPassword = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
		try? NewsletterSyncManager.shared.saveConfiguration(cfg, appPassword: cleanedPassword.isEmpty ? nil : cleanedPassword)
	}

	func saveSettings() {
		saveFeedback = nil
		let cleanedPassword = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
		if cleanedPassword != appPassword {
			appPassword = cleanedPassword
		}
		var cfg = buildConfig()
		if !cfg.isEnabled && !cfg.host.isEmpty && !cfg.username.isEmpty && !cleanedPassword.isEmpty {
			cfg.isEnabled = true
		}
		do {
			try NewsletterSyncManager.shared.saveConfiguration(cfg, appPassword: cleanedPassword)
			if isEnabled != cfg.isEnabled {
				isEnabled = cfg.isEnabled
			}
			saveFeedback = ActionFeedback(
				message: NSLocalizedString("Configuration saved.", comment: "IMAP saved"),
				isError: false
			)
		} catch {
			saveFeedback = ActionFeedback(
				message: error.localizedDescription,
				isError: true
			)
		}
	}

	func testConnection() {
		testFeedback = nil
		let cfg = buildConfig()
		let cleanedPassword = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
		if cleanedPassword != appPassword {
			appPassword = cleanedPassword
		}
		isTesting = true
		Task {
			defer { isTesting = false }
			do {
				let mailboxes = try await NewsletterSyncManager.shared.testConnection(config: cfg, appPassword: cleanedPassword)
				availableMailboxes = mailboxes.sorted()
				testFeedback = ActionFeedback(
					message: String(format: NSLocalizedString("Connected! Found %d mailboxes/labels.", comment: "IMAP connected"), mailboxes.count),
					isError: false
				)
			} catch {
				testFeedback = ActionFeedback(
					message: error.localizedDescription,
					isError: true
				)
			}
		}
	}

	func syncNow() {
		syncFeedback = nil
		let cfg = buildConfig()
		let cleanedPassword = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
		if cleanedPassword != appPassword {
			appPassword = cleanedPassword
		}
		do {
			try NewsletterSyncManager.shared.saveConfiguration(cfg, appPassword: cleanedPassword)
		} catch {
			syncFeedback = ActionFeedback(
				message: error.localizedDescription,
				isError: true
			)
			return
		}
		isSyncing = true
		Task {
			defer { isSyncing = false }
			do {
				let count = try await NewsletterSyncManager.shared.syncNow()
				lastSyncDate = NewsletterSyncManager.shared.lastSyncDate
				lastSyncedCount = NewsletterSyncManager.shared.lastSyncedCount
				syncFeedback = ActionFeedback(
					message: String(format: NSLocalizedString("Synced %d new newsletter articles.", comment: "Sync finished"), count),
					isError: false
				)
			} catch {
				syncFeedback = ActionFeedback(
					message: error.localizedDescription,
					isError: true
				)
			}
		}
	}

	func purgeExpiredTrashNow() {
		errorMessage = nil
		statusMessage = nil
		isProcessingTrash = true
		Task {
			defer { isProcessingTrash = false }
			let purgedCount = await TrashRetentionManager.shared.purgeExpiredTrashAcrossAllAccounts()
			if purgedCount == 0 {
				statusMessage = NSLocalizedString("No expired articles in Trash.", comment: "No expired trash")
			} else {
				statusMessage = String(format: NSLocalizedString("Permanently deleted %d expired articles from local storage and iCloud.", comment: "Purged expired trash"), purgedCount)
			}
		}
	}

	func emptyTrashNow() {
		errorMessage = nil
		statusMessage = nil
		isProcessingTrash = true
		Task {
			defer { isProcessingTrash = false }
			do {
				let removedCount = try await TrashRetentionManager.shared.emptyTrash()
				if removedCount == 0 {
					statusMessage = NSLocalizedString("Trash is already empty.", comment: "Trash already empty")
				} else {
					statusMessage = String(format: NSLocalizedString("Permanently deleted %d articles from Trash and iCloud.", comment: "Emptied trash"), removedCount)
				}
			} catch {
				errorMessage = error.localizedDescription
			}
		}
	}
}
