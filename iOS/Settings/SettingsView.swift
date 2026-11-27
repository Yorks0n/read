//
//  SettingsView.swift
//  Rillink-iOS
//
//  Redesigned clean grouped iOS Settings aligned with Rillink iOS Design Spec Section 16.
//

import SwiftUI
import UniformTypeIdentifiers
import RSCore
import Account

struct SettingsView: View {

	let presentingViewController: UIViewController?

	init(presentingViewController: UIViewController? = nil) {
		self.presentingViewController = presentingViewController
	}

	init(presentingParentController: RootSplitViewController?) {
		self.presentingViewController = presentingParentController
	}

	@Environment(\.dismiss) private var dismiss
	@Environment(\.openURL) private var openURL
	@State private var model = SettingsModel()
	@State private var path = [SettingsDestination]()
	@State private var opmlAccount: Account?
	@State private var isShowingOPMLImporter = false
	@State private var opmlExportURL: URL?
	@State private var safariURL: URL?
	@State private var alert: SettingsAlert?

	// Direct bound preferences (Spec Section 16)
	@State private var startPage: StartPageOption = AppDefaults.startPageOption
	@State private var showAllArticles: Bool = AppDefaults.showAllArticlesFeed
	@State private var unreadCountDisplay: UnreadCountDisplay = AppDefaults.unreadCountDisplay
	@State private var useSystemBrowser: Bool = AppDefaults.useSystemBrowser

	@State private var colorPalette: UserInterfaceColorPalette = AppDefaults.userInterfaceColorPalette
	@State private var articleListStyle: ArticleListStyle = AppDefaults.articleListStyle
	@State private var accentColor: AccentColorOption = AppDefaults.accentColorOption

	@State private var readerFontFamily: ReaderFontFamily = AppDefaults.readerFontFamily
	@State private var readerFontSize: Int = AppDefaults.readerFontSize
	@State private var readerLineHeight: Double = AppDefaults.readerLineHeightValue
	@State private var readerMargin: Int = AppDefaults.readerHorizontalMargin
	@State private var markAsReadOnOpening: Bool = AppDefaults.markAsReadOnOpening

	var body: some View {
		NavigationStack(path: $path) {
			List {
				// 1. GENERAL (Spec Section 16)
				Section(NSLocalizedString("General", comment: "Settings section: General")) {
					Picker(NSLocalizedString("Start Page", comment: "Start Page setting"), selection: $startPage) {
						ForEach(StartPageOption.allCases) { option in
							Text(option.displayName).tag(option)
						}
					}
					.onChange(of: startPage) { _, newValue in
						AppDefaults.startPageOption = newValue
					}

					Toggle(NSLocalizedString("Show All Articles", comment: "Show All Articles toggle"), isOn: $showAllArticles)
						.onChange(of: showAllArticles) { _, newValue in
							AppDefaults.showAllArticlesFeed = newValue
						}

					Picker(NSLocalizedString("Unread Counts", comment: "Unread counts setting"), selection: $unreadCountDisplay) {
						Text(NSLocalizedString("Show", comment: "Show unread counts")).tag(UnreadCountDisplay.count)
						Text(NSLocalizedString("Hide", comment: "Hide unread counts")).tag(UnreadCountDisplay.hidden)
					}
					.onChange(of: unreadCountDisplay) { _, newValue in
						AppDefaults.unreadCountDisplay = newValue
					}

					Toggle(NSLocalizedString("Open Links in Default Browser", comment: "System browser toggle"), isOn: $useSystemBrowser)
						.onChange(of: useSystemBrowser) { _, newValue in
							AppDefaults.useSystemBrowser = newValue
						}

					Button {
						openSystemSettings()
					} label: {
						Label(NSLocalizedString("Notifications & System Settings", comment: "System settings"), systemImage: "gear")
							.foregroundStyle(Color.primary)
					}
				}

				// 2. APPEARANCE (Spec Section 16)
				Section(NSLocalizedString("Appearance", comment: "Settings section: Appearance")) {
					Picker(NSLocalizedString("Theme", comment: "Theme setting"), selection: $colorPalette) {
						Text(NSLocalizedString("System", comment: "System theme")).tag(UserInterfaceColorPalette.automatic)
						Text(NSLocalizedString("Light", comment: "Light theme")).tag(UserInterfaceColorPalette.light)
						Text(NSLocalizedString("Dark", comment: "Dark theme")).tag(UserInterfaceColorPalette.dark)
					}
					.onChange(of: colorPalette) { _, newValue in
						AppDefaults.userInterfaceColorPalette = newValue
					}

					Picker(NSLocalizedString("Article List", comment: "Article List layout"), selection: $articleListStyle) {
						ForEach(ArticleListStyle.allCases) { style in
							Text(style.displayName).tag(style)
						}
					}
					.onChange(of: articleListStyle) { _, newValue in
						AppDefaults.articleListStyle = newValue
					}

					Picker(NSLocalizedString("Accent Color", comment: "Accent Color setting"), selection: $accentColor) {
						ForEach(AccentColorOption.allCases) { option in
							Text(option.displayName).tag(option)
						}
					}
					.onChange(of: accentColor) { _, newValue in
						AppDefaults.accentColorOption = newValue
					}
				}

				// 3. READING (Spec Section 16)
				Section(NSLocalizedString("Reading", comment: "Settings section: Reading")) {
					Picker(NSLocalizedString("Typeface", comment: "Typeface setting"), selection: $readerFontFamily) {
						ForEach(ReaderFontFamily.allCases) { family in
							Text(family.displayName).tag(family)
						}
					}
					.onChange(of: readerFontFamily) { _, newValue in
						AppDefaults.readerFontFamily = newValue
					}

					Stepper(value: $readerFontSize, in: 14...24) {
						LabeledContent(NSLocalizedString("Text Size", comment: "Text Size"), value: "\(readerFontSize) pt")
					}
					.onChange(of: readerFontSize) { _, newValue in
						AppDefaults.readerFontSize = newValue
					}

					Stepper(value: $readerLineHeight, in: 1.40...2.00, step: 0.05) {
						LabeledContent(NSLocalizedString("Line Height", comment: "Line Height"), value: String(format: "%.2f", readerLineHeight))
					}
					.onChange(of: readerLineHeight) { _, newValue in
						AppDefaults.readerLineHeightValue = newValue
					}

					Stepper(value: $readerMargin, in: 16...36, step: 2) {
						LabeledContent(NSLocalizedString("Horizontal Margins", comment: "Reader margins"), value: "\(readerMargin) pt")
					}
					.onChange(of: readerMargin) { _, newValue in
						AppDefaults.readerHorizontalMargin = newValue
					}

					Toggle(NSLocalizedString("Mark as Read on Opening", comment: "Auto mark read"), isOn: $markAsReadOnOpening)
						.onChange(of: markAsReadOnOpening) { _, newValue in
							AppDefaults.markAsReadOnOpening = newValue
						}

					NavigationLink(value: SettingsDestination.articles) {
						Label(NSLocalizedString("Article Themes & JavaScript", comment: "Article themes"), systemImage: "doc.richtext")
					}

					NavigationLink(value: SettingsDestination.translation) {
						LabeledContent {
							Text(model.translationProviderShortName)
								.foregroundStyle(.secondary)
						} label: {
							Label(NSLocalizedString("Translation", comment: "Translation settings row"), systemImage: "translate")
						}
					}
				}

				// 4. ACCOUNTS & NEWSLETTER
				Section(NSLocalizedString("Accounts & Newsletter", comment: "Settings section: Accounts")) {
					ForEach(model.accounts, id: \.accountID) { account in
						NavigationLink(value: SettingsDestination.account(accountID: account.accountID)) {
							Label {
								Text(account.nameForDisplay)
									.foregroundStyle(Color.primary)
							} icon: {
								Image(uiImage: Assets.accountImage(account.type))
									.resizable()
									.scaledToFit()
									.frame(width: 22, height: 22)
							}
						}
					}

					NavigationLink(value: SettingsDestination.addAccount) {
						Label(NSLocalizedString("Add Account", comment: "Add Account"), systemImage: "plus")
					}

					NavigationLink(value: SettingsDestination.newslettersIMAP) {
						LabeledContent {
							Text(model.isNewsletterConfigured
								 ? NSLocalizedString("Connected", comment: "IMAP connected")
								 : NSLocalizedString("Not Configured", comment: "IMAP not configured"))
								.foregroundStyle(.secondary)
						} label: {
							Label(NSLocalizedString("Newsletter (IMAP)", comment: "Newsletter IMAP"), systemImage: "envelope")
						}
					}
				}

				// 5. SUBSCRIPTIONS
				Section(NSLocalizedString("Subscriptions", comment: "Settings section: Subscriptions")) {
					importSubscriptionsRow
					exportSubscriptionsRow
				}

				// 6. STORAGE & RETENTION
				Section(NSLocalizedString("Storage & Retention", comment: "Settings section: Storage")) {
					NavigationLink(value: SettingsDestination.storageAndCache) {
						LabeledContent {
							Text(ArchiveStorage.shared.formattedDiskUsage)
								.foregroundStyle(.secondary)
						} label: {
							Label(NSLocalizedString("Storage, Archive & Trash", comment: "Storage settings"), systemImage: "internaldrive")
						}
					}
				}

				// 7. TROUBLESHOOTING & ABOUT
				Section(NSLocalizedString("Diagnostics", comment: "Settings section: Diagnostics")) {
					NavigationLink(value: SettingsDestination.errorLog) {
						Label(NSLocalizedString("Error Log", comment: "Error Log"), systemImage: "exclamationmark.triangle")
					}
					NavigationLink(value: SettingsDestination.activityLog) {
						Label(NSLocalizedString("Activity Log", comment: "Activity Log"), systemImage: "clock.arrow.circlepath")
					}
					NavigationLink(value: SettingsDestination.accountStats) {
						Label(NSLocalizedString("Account Stats", comment: "Account Stats"), systemImage: "chart.bar")
					}
					if model.showCloudKitStats {
						NavigationLink(value: SettingsDestination.cloudKitStats) {
							Label(NSLocalizedString("iCloud Storage Stats", comment: "iCloud Stats"), systemImage: "icloud")
						}
					}
				}

				Section {
					NavigationLink(value: SettingsDestination.about) {
						Label(NSLocalizedString("About Rillink", comment: "About Rillink"), systemImage: "info.circle")
					}
				} footer: {
					Text(verbatim: "Rillink \(Bundle.main.versionNumber) (build \(Bundle.main.buildNumber))")
						.font(.caption2)
						.foregroundStyle(.secondary)
						.textSelection(.enabled)
				}
			}
			.navigationTitle(NSLocalizedString("Settings", comment: "Settings"))
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button(NSLocalizedString("Done", comment: "Done")) {
						dismiss()
					}
				}
			}
			.navigationDestination(for: SettingsDestination.self) { destination in
				destinationView(destination)
			}
		}
		.tint(Color(uiColor: DesignTokens.Colors.accentAction))
		.fileImporter(isPresented: $isShowingOPMLImporter, allowedContentTypes: Self.opmlContentTypes) { result in
			if case .success(let url) = result, let opmlAccount {
				importOPML(url, into: opmlAccount)
			}
		}
		.fileMover(isPresented: isShowingOPMLExporter, file: opmlExportURL) { _ in }
		.sheet(isPresented: isShowingSafari) {
			if let safariURL {
				SafariView(url: safariURL)
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: .didBeginDownloadingTheme)) { _ in
			safariURL = nil
		}
		.alert(alert?.title ?? "", isPresented: isShowingAlert, presenting: alert) { _ in
			Button(NSLocalizedString("OK", comment: "OK button")) {}
		} message: { alert in
			Text(verbatim: alert.message)
		}
	}
}

// MARK: - Rows & Destinations

private extension SettingsView {

	@ViewBuilder var importSubscriptionsRow: some View {
		if model.activeAccounts.count > 1 {
			Menu {
				Section(NSLocalizedString("Choose an account to receive the imported feeds and folders", comment: "Import Account")) {
					ForEach(model.activeAccounts, id: \.accountID) { account in
						Button(account.nameForDisplay) {
							importSubscriptions(into: account)
						}
					}
				}
			} label: {
				Label(NSLocalizedString("Import Subscriptions (OPML)", comment: "Import OPML"), systemImage: "square.and.arrow.down")
					.foregroundStyle(Color.primary)
			}
		} else {
			Button {
				guard let account = model.activeAccounts.first else {
					alert = SettingsAlert(title: NSLocalizedString("Error", comment: "Error"), message: NSLocalizedString("You must have at least one active account.", comment: "Missing active account"))
					return
				}
				importSubscriptions(into: account)
			} label: {
				Label(NSLocalizedString("Import Subscriptions (OPML)", comment: "Import OPML"), systemImage: "square.and.arrow.down")
					.foregroundStyle(Color.primary)
			}
		}
	}

	@ViewBuilder var exportSubscriptionsRow: some View {
		if model.accounts.count > 1 {
			Menu {
				Section(NSLocalizedString("Choose an account with the subscriptions to export", comment: "Export Account")) {
					ForEach(model.accounts, id: \.accountID) { account in
						Button(account.nameForDisplay) {
							exportOPML(account)
						}
					}
				}
			} label: {
				Label(NSLocalizedString("Export Subscriptions (OPML)", comment: "Export OPML"), systemImage: "square.and.arrow.up")
					.foregroundStyle(Color.primary)
			}
		} else {
			Button {
				if let account = model.accounts.first {
					exportOPML(account)
				}
			} label: {
				Label(NSLocalizedString("Export Subscriptions (OPML)", comment: "Export OPML"), systemImage: "square.and.arrow.up")
					.foregroundStyle(Color.primary)
			}
		}
	}

	@ViewBuilder func destinationView(_ destination: SettingsDestination) -> some View {
		switch destination {
		case .account(let accountID):
			if let account = AccountManager.shared.existingAccount(accountID: accountID) {
				AccountInspectorView(account: account, isModal: false)
			}
		case .addAccount:
			AddAccountView(presentationAnchor: presentingViewController?.view.window) {
				var transaction = Transaction()
				transaction.disablesAnimations = true
				withTransaction(transaction) {
					if !path.isEmpty {
						path.removeLast()
					}
				}
			}
		case .newslettersIMAP:
			IMAPNewsletterSettingsView()
		case .storageAndCache:
			StorageAndCacheSettingsView()
		case .articles:
			ArticlesSettingsView(importTheme: { url in
				guard let controller = presentingViewController?.presentedViewController ?? presentingViewController else {
					return
				}
				try ArticleThemeImporter.importTheme(controller: controller, url: url)
			})
		case .translation:
			TranslationSettingsView()
		case .errorLog:
			ErrorLogView()
		case .activityLog:
			ActivityLogView()
		case .accountStats:
			AccountStatsView()
		case .cloudKitStats:
			CloudKitStatsView()
		case .about:
			AboutView()
		}
	}
}

// MARK: - Actions

private extension SettingsView {

	static var opmlContentTypes: [UTType] {
		var contentTypes: [UTType] = []
		if let opmlByExtension = UTType(filenameExtension: "opml") {
			contentTypes.append(opmlByExtension)
		}
		if let registeredOPML = UTType("org.opml.opml") {
			contentTypes.append(registeredOPML)
		}
		contentTypes.append(.xml)
		return contentTypes
	}

	var isShowingOPMLExporter: Binding<Bool> {
		Binding {
			opmlExportURL != nil
		} set: { isShowing in
			if !isShowing {
				opmlExportURL = nil
			}
		}
	}

	var isShowingSafari: Binding<Bool> {
		Binding {
			safariURL != nil
		} set: { isShowing in
			if !isShowing {
				safariURL = nil
			}
		}
	}

	var isShowingAlert: Binding<Bool> {
		Binding {
			alert != nil
		} set: { isShowing in
			if !isShowing {
				alert = nil
			}
		}
	}

	func openSystemSettings() {
		if let url = URL(string: UIApplication.openSettingsURLString) {
			openURL(url)
		}
	}

	func importSubscriptions(into account: Account) {
		opmlAccount = account
		isShowingOPMLImporter = true
	}

	func importOPML(_ url: URL, into account: Account) {
		let isAccessing = url.startAccessingSecurityScopedResource()
		account.importOPML(url) { result in
			if isAccessing {
				url.stopAccessingSecurityScopedResource()
			}
			if case .failure = result {
				let title = NSLocalizedString("Import Failed", comment: "Import Failed")
				let message = NSLocalizedString("We were unable to process the selected file. Please ensure that it is a properly formatted OPML file.", comment: "Import Failed Message")
				alert = SettingsAlert(title: title, message: message)
			}
		}
	}

	func exportOPML(_ account: Account) {
		let accountName = account.nameForDisplay.replacingOccurrences(of: " ", with: "").trimmingCharacters(in: .whitespaces)
		let filename = "Subscriptions-\(accountName).opml"
		let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
		do {
			try account.logActivity(kind: .exportOPML, detail: filename) {
				let opmlString = OPMLExporter.OPMLString(with: account, title: filename)
				try opmlString.write(to: tempFile, atomically: true, encoding: .utf8)
			}
		} catch {
			alert = SettingsAlert(title: "OPML Export Error", message: error.localizedDescription)
			return
		}
		opmlExportURL = tempFile
	}
}

// MARK: - SettingsModel & Supporting Types

@MainActor @Observable final class SettingsModel {

	private(set) var accounts = [Account]()
	private(set) var activeAccounts = [Account]()
	private(set) var showCloudKitStats = false
	private(set) var isNewsletterConfigured = false
	private(set) var translationProviderShortName = TranslationSettingsStore.shared.config.providerKind.shortName

	init() {
		update()
		let center = NotificationCenter.default
		let names: [Notification.Name] = [
			.UserDidAddAccount,
			.UserDidDeleteAccount,
			.DisplayNameDidChange,
			.AccountStateDidChange,
			.newsletterConfigurationDidSync,
			.translationSettingsDidChange
		]
		for name in names {
			center.addObserver(self, selector: #selector(handleUpdate), name: name, object: nil)
		}
	}

	@objc private func handleUpdate() {
		update()
	}

	private func update() {
		accounts = AccountManager.shared.sortedAccounts
		activeAccounts = AccountManager.shared.sortedActiveAccounts
		showCloudKitStats = AccountManager.shared.hasiCloudAccount
		isNewsletterConfigured = SmartFeedsController.shared.shouldShowNewsletterFeed
		translationProviderShortName = TranslationSettingsStore.shared.config.providerKind.shortName
	}
}

private enum SettingsDestination: Hashable {
	case account(accountID: String)
	case addAccount
	case newslettersIMAP
	case storageAndCache
	case articles
	case translation
	case errorLog
	case activityLog
	case accountStats
	case cloudKitStats
	case about
}

private struct SettingsAlert {
	let title: String
	let message: String
}
