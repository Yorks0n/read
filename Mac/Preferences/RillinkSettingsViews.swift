//
//  RillinkSettingsViews.swift
//  NetNewsWire
//
//  Rillink V1.0 native macOS Settings panels matching Design/rillink-macos-prototype.html:
//  General, Appearance, Accounts, Inbox & Mail, Storage, and Advanced.
//

import AppKit
import SwiftUI
import Account
import ArticlesDatabase
import EmailImporter
import RSCore
import RSWeb

// MARK: - Unified Rillink Settings Controls

/// Unified Rillink quiet dropdown control for SwiftUI Settings forms, backed by `RillinkDropdownPresenter`.
struct RillinkSettingsDropdown<Selection: Hashable>: View {

	struct Option: Identifiable {
		let id: String
		let value: Selection
		let title: String
		let isSeparatorBefore: Bool

		init(value: Selection, title: String, isSeparatorBefore: Bool = false) {
			self.id = "\(value.hashValue)_\(title)"
			self.value = value
			self.title = title
			self.isSeparatorBefore = isSeparatorBefore
		}
	}

	let label: String
	@Binding var selection: Selection
	let options: [Option]

	@State private var isOpen = false

	init(label: String = "", selection: Binding<Selection>, options: [Option]) {
		self.label = label
		self._selection = selection
		self.options = options
	}

	private var currentTitle: String {
		options.first(where: { $0.value == selection })?.title ?? ""
	}

	var body: some View {
		if label.isEmpty {
			dropdownControl
		} else {
			HStack(alignment: .center, spacing: 12) {
				Text(label)
				Spacer(minLength: 12)
				dropdownControl
			}
		}
	}

	private var dropdownControl: some View {
		RillinkDropdownAnchorRepresentable(
			title: currentTitle,
			isOpen: $isOpen,
			onTrigger: { anchorView in
				var items = [RillinkDropdownItem]()
				for opt in options {
					if opt.isSeparatorBefore {
						items.append(.separator)
					}
					items.append(
						RillinkDropdownItem(
							id: opt.id,
							title: opt.title,
							isSelected: opt.value == selection
						) {
							selection = opt.value
						}
					)
				}
				isOpen = true
				RillinkDropdownPresenter.shared.toggle(
					items: items,
					relativeTo: anchorView,
					alignTrailing: true,
					minWidth: max(180, anchorView.bounds.width)
				) {
					isOpen = false
				}
			}
		)
		.fixedSize()
	}
}

private struct RillinkDropdownAnchorRepresentable: NSViewRepresentable {
	let title: String
	@Binding var isOpen: Bool
	let onTrigger: (NSView) -> Void

	func makeNSView(context: Context) -> RillinkDropdownTriggerButton {
		let button = RillinkDropdownTriggerButton()
		button.onClick = { view in
			onTrigger(view)
		}
		return button
	}

	func updateNSView(_ nsView: RillinkDropdownTriggerButton, context: Context) {
		nsView.update(title: title, isOpen: isOpen)
		nsView.onClick = { view in
			onTrigger(view)
		}
	}
}

private final class RillinkDropdownTriggerButton: NSView {

	var onClick: ((NSView) -> Void)?

	private let titleLabel = NSTextField(labelWithString: "")
	private let chevronView = NSImageView()
	private var trackingAreaRef: NSTrackingArea?
	private var isHovered = false {
		didSet {
			if isHovered != oldValue {
				applyStyle()
			}
		}
	}
	private var isOpen = false {
		didSet {
			if isOpen != oldValue {
				applyStyle()
			}
		}
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	override var intrinsicContentSize: NSSize {
		let labelW = ceil(titleLabel.intrinsicContentSize.width)
		return NSSize(width: max(84, labelW + 34), height: 28)
	}

	override var firstBaselineOffsetFromTop: CGFloat {
		18.5
	}

	override var lastBaselineOffsetFromBottom: CGFloat {
		9.5
	}

	private func commonInit() {
		wantsLayer = true
		layer?.cornerRadius = 7.0
		layer?.borderWidth = 1.0

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.isSelectable = false
		addSubview(titleLabel)

		chevronView.translatesAutoresizingMaskIntoConstraints = false
		chevronView.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.0, weight: .semibold))
		addSubview(chevronView)

		NSLayoutConstraint.activate([
			heightAnchor.constraint(equalToConstant: 28),
			titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
			titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
			titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),

			chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
			chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
			chevronView.widthAnchor.constraint(equalToConstant: 11),
			chevronView.heightAnchor.constraint(equalToConstant: 11)
		])

		applyStyle(animated: false)
	}

	func update(title: String, isOpen: Bool) {
		if titleLabel.stringValue != title {
			titleLabel.stringValue = title
			invalidateIntrinsicContentSize()
		}
		self.isOpen = isOpen
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyStyle(animated: false)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let existing = trackingAreaRef {
			removeTrackingArea(existing)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingAreaRef = area
	}

	override func resetCursorRects() {
		addCursorRect(bounds, cursor: .pointingHand)
	}

	override func mouseEntered(with event: NSEvent) {
		super.mouseEntered(with: event)
		isHovered = true
	}

	override func mouseExited(with event: NSEvent) {
		super.mouseExited(with: event)
		isHovered = false
	}

	override func mouseDown(with event: NSEvent) {
		onClick?(self)
	}

	private func applyStyle(animated: Bool = true) {
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		chevronView.contentTintColor = DesignTokens.Colors.textMetadata
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bg = (isHovered || isOpen) ? DesignTokens.Colors.surfaceHover.cgColor : DesignTokens.Colors.surfaceCanvas.cgColor
			let border = (isHovered || isOpen) ? DesignTokens.Colors.borderPopover.cgColor : DesignTokens.Colors.borderHairline.cgColor
			Motion.animateHoverLayer(layer, backgroundColor: bg, borderColor: border, animated: animated)
		}
	}
}

/// Clean prototype-matched pill switch (`36x20`, smooth ease-out thumb slide).
private struct RillinkToggleSwitch: View {
	@Binding var isOn: Bool
	var disabled: Bool = false

	var body: some View {
		Button {
			guard !disabled else {
				return
			}
			withAnimation(.easeOut(duration: 0.18)) {
				isOn.toggle()
			}
		} label: {
			ZStack(alignment: isOn ? .trailing : .leading) {
				Capsule(style: .continuous)
					.fill(isOn ? Color(nsColor: DesignTokens.Colors.accentAction) : Color(nsColor: DesignTokens.Colors.surfaceSelection))
					.frame(width: 36, height: 20)

				Circle()
					.fill(Color.white)
					.shadow(color: Color.black.opacity(0.20), radius: 1.5, x: 0, y: 1)
					.frame(width: 16, height: 16)
					.padding(2)
			}
		}
		.buttonStyle(.plain)
		.opacity(disabled ? 0.5 : 1.0)
		.onHover { inside in
			if inside && !disabled {
				NSCursor.pointingHand.push()
			} else {
				NSCursor.pop()
			}
		}
	}
}

/// Prototype `.setting-section-title` uppercase metadata label.
private struct RillinkSettingsSectionHeader: View {
	let title: String
	var topPadding: CGFloat = 0

	var body: some View {
		Text(title.uppercased())
			.font(.system(size: 11, weight: .semibold))
			.tracking(0.45)
			.foregroundStyle(Color(nsColor: DesignTokens.Colors.textMetadata))
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.top, topPadding)
			.padding(.bottom, 6)
	}
}

/// Prototype `.setting-row` with crisp single-line title vertically aligned with the right-hand control.
private struct RillinkSettingsRow<Control: View>: View {
	let title: String
	var showsDivider: Bool = true
	@ViewBuilder let control: () -> Control

	var body: some View {
		VStack(spacing: 0) {
			HStack(alignment: .center, spacing: 16) {
				Text(title)
					.font(.system(size: 13, weight: .regular))
					.foregroundStyle(Color(nsColor: DesignTokens.Colors.textPrimary))
					.lineLimit(1)
				Spacer(minLength: 12)
				control()
			}
			.frame(minHeight: 42)

			if showsDivider {
				Rectangle()
					.fill(Color(nsColor: DesignTokens.Colors.borderHairline))
					.frame(height: 1)
			}
		}
	}
}

/// Quiet prototype `.btn-ghost` button.
private struct RillinkGhostButton: View {
	let title: String
	var isDisabled: Bool = false
	let action: () -> Void
	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.system(size: 12, weight: .medium))
				.foregroundStyle(Color(nsColor: DesignTokens.Colors.textPrimary))
				.padding(.horizontal, 11)
				.padding(.vertical, 5.5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(Color(nsColor: isHovered ? DesignTokens.Colors.surfaceSelection : DesignTokens.Colors.surfaceHover))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.stroke(Color(nsColor: DesignTokens.Colors.borderHairline), lineWidth: 1)
				)
		}
		.buttonStyle(.plain)
		.disabled(isDisabled)
		.opacity(isDisabled ? 0.5 : 1.0)
		.onHover { hovering in
			withAnimation(.easeOut(duration: 0.12)) {
				isHovered = hovering && !isDisabled
			}
		}
	}
}

/// Primary accent button (`.btn-primary`).
private struct RillinkPrimaryButton: View {
	let title: String
	var isDisabled: Bool = false
	let action: () -> Void
	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.system(size: 12, weight: .medium))
				.foregroundStyle(Color.white)
				.padding(.horizontal, 12)
				.padding(.vertical, 6)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(Color(nsColor: DesignTokens.Colors.accentAction).opacity(isHovered ? 0.90 : 1.0))
				)
		}
		.buttonStyle(.plain)
		.disabled(isDisabled)
		.opacity(isDisabled ? 0.5 : 1.0)
		.onHover { hovering in
			withAnimation(.easeOut(duration: 0.12)) {
				isHovered = hovering && !isDisabled
			}
		}
	}
}

/// Destructive soft button (`.btn-danger-ghost`).
private struct RillinkDangerGhostButton: View {
	let title: String
	var isDisabled: Bool = false
	let action: () -> Void
	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.system(size: 12, weight: .medium))
				.foregroundStyle(Color(nsColor: DesignTokens.Colors.gestureDelete))
				.padding(.horizontal, 10)
				.padding(.vertical, 5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(Color(nsColor: DesignTokens.Colors.gestureDelete).opacity(isHovered ? 0.18 : 0.08))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.stroke(Color(nsColor: DesignTokens.Colors.gestureDelete).opacity(0.40), lineWidth: 1)
				)
		}
		.buttonStyle(.plain)
		.disabled(isDisabled)
		.opacity(isDisabled ? 0.5 : 1.0)
		.onHover { hovering in
			withAnimation(.easeOut(duration: 0.12)) {
				isHovered = hovering && !isDisabled
			}
		}
	}
}

/// Prototype `.setting-input` styled text field.
private struct RillinkSettingsTextField: View {
	let label: String
	let placeholder: String
	@Binding var text: String
	var isSecure: Bool = false

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(label)
				.font(.system(size: 11, weight: .medium))
				.foregroundStyle(Color(nsColor: DesignTokens.Colors.textMetadata))
			Group {
				if isSecure {
					SecureField(placeholder, text: $text)
				} else {
					TextField(placeholder, text: $text)
				}
			}
			.textFieldStyle(.plain)
			.font(.system(size: 12))
			.foregroundStyle(Color(nsColor: DesignTokens.Colors.textPrimary))
			.padding(.horizontal, 9)
			.padding(.vertical, 6)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(Color(nsColor: DesignTokens.Colors.surfaceCanvas))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.stroke(Color(nsColor: DesignTokens.Colors.borderHairline), lineWidth: 1)
			)
		}
	}
}

private struct RillinkSettingsPageContainer<Content: View>: View {
	@ViewBuilder let content: () -> Content

	var body: some View {
		ScrollView(.vertical, showsIndicators: true) {
			VStack(alignment: .leading, spacing: 0) {
				content()
			}
			.padding(.horizontal, 22)
			.padding(.top, 18)
			.padding(.bottom, 22)
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.background(Color(nsColor: DesignTokens.Colors.surfaceCanvas))
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

// MARK: - 1. General Settings

struct RillinkGeneralSettingsView: View {

	@State private var selectedBrowserID: String
	@State private var refreshInterval: RefreshInterval
	@State private var refreshOnLaunch: Bool
	@State private var unreadCountDisplay: UnreadCountDisplay
	@State private var showAllArticlesFeed: Bool
	@State private var openInBackground: Bool

	private let browsers: [MacWebBrowser]
	private static let systemDefaultBrowserTag = "__system_default__"

	init() {
		self.browsers = MacWebBrowser.sortedBrowsers()
		_selectedBrowserID = State(initialValue: AppDefaults.defaultBrowserID ?? Self.systemDefaultBrowserTag)
		_refreshInterval = State(initialValue: AppDefaults.refreshInterval)
		_refreshOnLaunch = State(initialValue: AppDefaults.refreshOnLaunch)
		_unreadCountDisplay = State(initialValue: AppDefaults.unreadCountDisplay)
		_showAllArticlesFeed = State(initialValue: AppDefaults.showAllArticlesFeed)
		_openInBackground = State(initialValue: AppDefaults.openInBrowserInBackground)
	}

	private var browserOptions: [RillinkSettingsDropdown<String>.Option] {
		let defaultName = MacWebBrowser.default.name ?? NSLocalizedString("Safari", comment: "Default browser fallback")
		var opts = [
			RillinkSettingsDropdown<String>.Option(
				value: Self.systemDefaultBrowserTag,
				title: String(format: NSLocalizedString("System Default (%@)", comment: "System default browser format"), defaultName)
			)
		]
		for (index, browser) in browsers.enumerated() {
			if let name = browser.name {
				opts.append(.init(value: browser.bundlePath, title: name, isSeparatorBefore: index == 0))
			}
		}
		return opts
	}

	var body: some View {
		RillinkSettingsPageContainer {
			RillinkSettingsSectionHeader(title: NSLocalizedString("Browser & Refresh", comment: "General browser & refresh section"))

			RillinkSettingsRow(title: NSLocalizedString("Default browser", comment: "Default browser row")) {
				RillinkSettingsDropdown(selection: $selectedBrowserID, options: browserOptions)
					.onChange(of: selectedBrowserID) { _, newValue in
						AppDefaults.defaultBrowserID = (newValue == Self.systemDefaultBrowserTag) ? nil : newValue
					}
			}

			RillinkSettingsRow(title: NSLocalizedString("Refresh feeds", comment: "Refresh feeds row")) {
				RillinkSettingsDropdown(
					selection: $refreshInterval,
					options: RefreshInterval.allCases.map { .init(value: $0, title: $0.description()) }
				)
				.onChange(of: refreshInterval) { _, newValue in
					AppDefaults.refreshInterval = newValue
				}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Refresh feeds on launch", comment: "Refresh feeds on launch row"),
				showsDivider: false
			) {
				RillinkToggleSwitch(isOn: $refreshOnLaunch)
					.onChange(of: refreshOnLaunch) { _, newValue in
						AppDefaults.refreshOnLaunch = newValue
					}
			}

			RillinkSettingsSectionHeader(
				title: NSLocalizedString("Sidebar & Reading", comment: "Sidebar & reading section"),
				topPadding: 16
			)

			RillinkSettingsRow(title: NSLocalizedString("Unread count display", comment: "Unread count display row")) {
				RillinkSettingsDropdown(
					selection: $unreadCountDisplay,
					options: [
						.init(value: .count, title: NSLocalizedString("Unread count", comment: "Unread count numbers")),
						.init(value: .dot, title: NSLocalizedString("Dot", comment: "Unread count dot")),
						.init(value: .hidden, title: NSLocalizedString("Hidden", comment: "Unread count hidden"))
					]
				)
				.onChange(of: unreadCountDisplay) { _, newValue in
					AppDefaults.unreadCountDisplay = newValue
				}
			}

			RillinkSettingsRow(title: NSLocalizedString("Show All Articles in sidebar", comment: "Show All Articles row")) {
				RillinkToggleSwitch(isOn: $showAllArticlesFeed)
					.onChange(of: showAllArticlesFeed) { _, newValue in
						AppDefaults.showAllArticlesFeed = newValue
					}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Open links in background", comment: "Open links in background row"),
				showsDivider: false
			) {
				RillinkToggleSwitch(isOn: $openInBackground)
					.onChange(of: openInBackground) { _, newValue in
						AppDefaults.openInBrowserInBackground = newValue
					}
			}
		}
	}
}

// MARK: - 2. Appearance Settings

struct RillinkAppearanceSettingsView: View {

	@State private var colorPalette: UserInterfaceColorPalette
	@State private var timelineDensity: TimelineDensity
	@State private var selectedThemeName: String
	@State private var grayscaleIcons: Bool
	@State private var reduceMotion: Bool

	init() {
		_colorPalette = State(initialValue: AppDefaults.userInterfaceColorPalette)
		_timelineDensity = State(initialValue: AppDefaults.timelineDensity)
		if ArticleThemesManager.shared.currentThemeName != "Read" {
			ArticleThemesManager.shared.currentThemeName = "Read"
		}
		_selectedThemeName = State(initialValue: "Read")
		_grayscaleIcons = State(initialValue: AppDefaults.grayscaleIcons)
		_reduceMotion = State(initialValue: AppDefaults.reduceMotionEnabled || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
	}

	var body: some View {
		RillinkSettingsPageContainer {
			RillinkSettingsSectionHeader(title: NSLocalizedString("Theme & Typography", comment: "Appearance section"))

			RillinkSettingsRow(title: NSLocalizedString("Appearance", comment: "Appearance mode row")) {
				RillinkSettingsDropdown(
					selection: $colorPalette,
					options: [
						.init(value: .automatic, title: NSLocalizedString("System", comment: "Appearance system")),
						.init(value: .light, title: NSLocalizedString("Light", comment: "Appearance light")),
						.init(value: .dark, title: NSLocalizedString("Dark", comment: "Appearance dark"))
					]
				)
				.onChange(of: colorPalette) { _, newValue in
					AppDefaults.userInterfaceColorPalette = newValue
				}
			}

			RillinkSettingsRow(title: NSLocalizedString("Article list density", comment: "Article list density row")) {
				RillinkSettingsDropdown(
					selection: $timelineDensity,
					options: TimelineDensity.allCases.map { .init(value: $0, title: $0.description) }
				)
				.onChange(of: timelineDensity) { _, newValue in
					AppDefaults.timelineDensity = newValue
				}
			}

			RillinkSettingsRow(title: NSLocalizedString("Article theme", comment: "Article theme row")) {
				RillinkSettingsDropdown(
					selection: $selectedThemeName,
					options: [.init(value: "Read", title: NSLocalizedString("Read (Default)", comment: "Read default theme"))]
				)
				.onChange(of: selectedThemeName) { _, newValue in
					ArticleThemesManager.shared.currentThemeName = newValue
				}
			}

			RillinkSettingsRow(title: NSLocalizedString("Grayscale feed icons", comment: "Grayscale feed icons row")) {
				RillinkToggleSwitch(isOn: $grayscaleIcons)
					.onChange(of: grayscaleIcons) { _, newValue in
						AppDefaults.grayscaleIcons = newValue
					}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Reduce Motion", comment: "Reduce motion row"),
				showsDivider: false
			) {
				RillinkToggleSwitch(isOn: $reduceMotion)
					.onChange(of: reduceMotion) { _, newValue in
						AppDefaults.reduceMotionEnabled = newValue
					}
			}
		}
	}
}

// MARK: - 3. Accounts Settings

struct RillinkAccountsSettingsView: View {

	let onAddAccount: () -> Void
	let onRequestDeleteAccount: (Account) -> Void

	@State private var accounts: [Account] = AccountManager.shared.sortedAccounts
	@State private var activeFlags: [String: Bool] = [:]

	var body: some View {
		RillinkSettingsPageContainer {
			RillinkSettingsSectionHeader(title: NSLocalizedString("Connected Sync Accounts", comment: "Accounts section"))

			VStack(spacing: 8) {
				ForEach(accounts, id: \.accountID) { account in
					accountCard(for: account)
				}
			}

			HStack(alignment: .center, spacing: 12) {
				Spacer()
				RillinkGhostButton(title: NSLocalizedString("+ Add Account…", comment: "Add Account button")) {
					onAddAccount()
				}
			}
			.padding(.top, 14)
		}
		.onAppear {
			reloadAccounts()
		}
		.onReceive(NotificationCenter.default.publisher(for: .UserDidAddAccount)) { _ in
			reloadAccounts()
		}
		.onReceive(NotificationCenter.default.publisher(for: .UserDidDeleteAccount)) { _ in
			reloadAccounts()
		}
		.onReceive(NotificationCenter.default.publisher(for: .DisplayNameDidChange)) { _ in
			reloadAccounts()
		}
	}

	private func accountCard(for account: Account) -> some View {
		let isActive = Binding<Bool>(
			get: { activeFlags[account.accountID] ?? account.isActive },
			set: { newValue in
				activeFlags[account.accountID] = newValue
				account.isActive = newValue
			}
		)
		let badge = badgeInfo(for: account, isActive: isActive.wrappedValue)
		let canDelete = account != AccountManager.shared.defaultAccount

		return HStack(alignment: .center, spacing: 12) {
			Text(account.nameForDisplay)
				.font(.system(size: 13, weight: .semibold))
				.foregroundStyle(Color(nsColor: DesignTokens.Colors.textPrimary))

			Spacer(minLength: 10)

			HStack(spacing: 10) {
				Text(badge.text)
					.font(.system(size: 11, weight: .medium))
					.foregroundStyle(badge.color)
					.padding(.horizontal, 8)
					.padding(.vertical, 2.5)
					.background(
						Capsule(style: .continuous)
							.fill(Color(nsColor: DesignTokens.Colors.surfaceSelection))
					)

				RillinkToggleSwitch(isOn: isActive)

				if canDelete {
					Button {
						onRequestDeleteAccount(account)
					} label: {
						Image(systemName: "trash")
							.font(.system(size: 11.5, weight: .regular))
							.foregroundStyle(Color(nsColor: DesignTokens.Colors.textMetadata))
							.frame(width: 24, height: 24)
					}
					.buttonStyle(.plain)
					.help(NSLocalizedString("Delete Account", comment: "Delete account tooltip"))
				}
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 10)
		.background(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.fill(Color(nsColor: DesignTokens.Colors.surfaceCanvas))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.stroke(Color(nsColor: DesignTokens.Colors.borderHairline), lineWidth: 1)
		)
	}

	private func badgeInfo(for account: Account, isActive: Bool) -> (text: String, color: Color) {
		if account.type == .onMyMac && !isActive {
			return (NSLocalizedString("Local", comment: "Local badge"), Color(nsColor: DesignTokens.Colors.textSecondary))
		}
		if isActive {
			let label = account.type == .onMyMac ? NSLocalizedString("Local", comment: "Local badge") : NSLocalizedString("Active", comment: "Active badge")
			return (label, Color(nsColor: DesignTokens.Colors.semanticArchive))
		}
		return (NSLocalizedString("Paused", comment: "Paused badge"), Color(nsColor: DesignTokens.Colors.textSecondary))
	}

	private func reloadAccounts() {
		let sorted = AccountManager.shared.sortedAccounts
		accounts = sorted
		var map = [String: Bool]()
		for acc in sorted {
			map[acc.accountID] = acc.isActive
		}
		activeFlags = map
	}
}

// MARK: - 4. Inbox & Mail Settings (macOS Prototype Style)

struct RillinkInboxMailSettingsView: View {

	private static let automaticAccountTag = "__automatic__"

	@State private var selectedTargetAccountID: String
	@State private var defaultExtractionMode: ReadLaterExtractionPreference
	@State private var autoFillClipboardURL: Bool

	@State private var isEnabled: Bool
	@State private var isShowingSetupForm: Bool = false
	@State private var selectedPreset: IMAPServerPreset
	@State private var host: String
	@State private var portText: String
	@State private var username: String
	@State private var appPassword: String
	@State private var recipientFilter: String
	@State private var mailbox: String
	@State private var syncPeriod: IMAPSyncPeriod
	@State private var autoSyncOnRefresh: Bool

	@State private var isTesting = false
	@State private var isSyncing = false
	@State private var isReloadingFromStore = false
	@State private var feedbackText: String?
	@State private var feedbackIsError = false

	private var eligibleAccounts: [Account] {
		ReadLaterManager.shared.eligibleAccounts
	}

	private var isMailboxConnected: Bool {
		isEnabled && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	init() {
		let readLater = ReadLaterManager.shared
		_selectedTargetAccountID = State(initialValue: readLater.preferredTargetAccountID ?? Self.automaticAccountTag)
		_defaultExtractionMode = State(initialValue: readLater.defaultExtractionPreference)
		_autoFillClipboardURL = State(initialValue: readLater.autoFillClipboardURL)

		let cfg = NewsletterSyncManager.shared.config
		_isEnabled = State(initialValue: cfg.isEnabled)
		_selectedPreset = State(initialValue: IMAPServerPreset.matching(host: cfg.host, port: cfg.port))
		_host = State(initialValue: cfg.host.isEmpty ? "imap.gmail.com" : cfg.host)
		_portText = State(initialValue: String(cfg.port))
		_username = State(initialValue: cfg.username)
		_recipientFilter = State(initialValue: cfg.recipientFilter ?? "")
		_mailbox = State(initialValue: cfg.mailbox.isEmpty ? "INBOX" : cfg.mailbox)
		_syncPeriod = State(initialValue: cfg.syncPeriod)
		_autoSyncOnRefresh = State(initialValue: cfg.autoSyncOnRefresh)
		_appPassword = State(initialValue: NewsletterSyncManager.shared.retrieveAppPassword(for: cfg) ?? "")
	}

	var body: some View {
		RillinkSettingsPageContainer {
			RillinkSettingsSectionHeader(title: NSLocalizedString("Inbox (Read Later)", comment: "Inbox settings section"))

			RillinkSettingsRow(title: NSLocalizedString("Default target account", comment: "Default target account row")) {
				RillinkSettingsDropdown(
					selection: $selectedTargetAccountID,
					options: [
						.init(value: Self.automaticAccountTag, title: NSLocalizedString("Automatic (Prefer iCloud)", comment: "Automatic target account"))
					] + eligibleAccounts.enumerated().map { idx, account in
						.init(value: account.accountID, title: account.nameForDisplay, isSeparatorBefore: idx == 0)
					}
				)
				.onChange(of: selectedTargetAccountID) { _, newValue in
					ReadLaterManager.shared.preferredTargetAccountID = (newValue == Self.automaticAccountTag) ? nil : newValue
				}
			}

			RillinkSettingsRow(title: NSLocalizedString("Default extraction mode", comment: "Extraction mode row")) {
				RillinkSettingsDropdown(
					selection: $defaultExtractionMode,
					options: ReadLaterExtractionPreference.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: defaultExtractionMode) { _, newValue in
					ReadLaterManager.shared.defaultExtractionPreference = newValue
				}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Auto-fill URL from clipboard", comment: "Clipboard auto fill row"),
				showsDivider: false
			) {
				RillinkToggleSwitch(isOn: $autoFillClipboardURL)
					.onChange(of: autoFillClipboardURL) { _, newValue in
						ReadLaterManager.shared.autoFillClipboardURL = newValue
					}
			}

			RillinkSettingsSectionHeader(
				title: NSLocalizedString("Email Newsletters (IMAP)", comment: "Email newsletters section"),
				topPadding: 16
			)

			if isMailboxConnected && !isShowingSetupForm {
				connectedMailboxSection
			} else if isShowingSetupForm {
				setupFormCard
			} else {
				emptyMailboxCard
			}

			if let feedbackText {
				Text(feedbackText)
					.font(.system(size: 11.5))
					.foregroundStyle(feedbackIsError ? Color(nsColor: DesignTokens.Colors.gestureDelete) : Color(nsColor: DesignTokens.Colors.semanticArchive))
					.padding(.top, 10)
			}
		}
		.onAppear {
			NewsletterSyncManager.shared.syncConfigurationWithiCloud()
			let cfg = NewsletterSyncManager.shared.config
			if !isShowingSetupForm && username.isEmpty && !cfg.username.isEmpty {
				reloadFromStore()
			} else if appPassword.isEmpty, let synced = NewsletterSyncManager.shared.retrieveAppPassword(for: cfg) {
				appPassword = synced
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: .newsletterConfigurationDidSync)) { _ in
			reloadFromStore()
		}
	}

	private var emptyMailboxCard: some View {
		HStack(alignment: .center, spacing: 14) {
			Text(NSLocalizedString("No Newsletter mailbox configured", comment: "Unconfigured mail title"))
				.font(.system(size: 13, weight: .medium))
				.foregroundStyle(Color(nsColor: DesignTokens.Colors.textPrimary))
			Spacer(minLength: 8)
			RillinkPrimaryButton(title: NSLocalizedString("+ Add Mailbox", comment: "Add mailbox button")) {
				feedbackText = nil
				withAnimation(.easeOut(duration: 0.16)) {
					isShowingSetupForm = true
				}
			}
		}
		.padding(14)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color(nsColor: DesignTokens.Colors.surfaceListPane))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.stroke(Color(nsColor: DesignTokens.Colors.borderHairline), lineWidth: 1)
		)
	}

	private var setupFormCard: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text(NSLocalizedString("Connect IMAP Mailbox", comment: "Connect IMAP title"))
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(Color(nsColor: DesignTokens.Colors.textPrimary))
				Spacer()
				RillinkSettingsDropdown(
					selection: $selectedPreset,
					options: IMAPServerPreset.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: selectedPreset) { _, preset in
					if let presetHost = preset.host {
						host = presetHost
						portText = String(preset.port)
					}
				}
			}

			LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
				RillinkSettingsTextField(label: "IMAP Server", placeholder: "imap.gmail.com", text: $host)
				RillinkSettingsTextField(label: "Port (SSL/TLS)", placeholder: "993", text: $portText)
				RillinkSettingsTextField(label: "Email Address", placeholder: "you@gmail.com", text: $username)
				RillinkSettingsTextField(label: "App Password", placeholder: "16-digit app password", text: $appPassword, isSecure: true)
				RillinkSettingsTextField(label: "Recipient Filter (Optional)", placeholder: "you+sub@gmail.com", text: $recipientFilter)
				RillinkSettingsTextField(label: "Mailbox / Gmail Label", placeholder: "INBOX / Newsletters", text: $mailbox)
			}

			HStack(spacing: 8) {
				Spacer()
				RillinkGhostButton(title: NSLocalizedString("Cancel", comment: "Cancel")) {
					feedbackText = nil
					withAnimation(.easeOut(duration: 0.16)) {
						isShowingSetupForm = false
					}
				}
				RillinkGhostButton(title: isTesting ? NSLocalizedString("Testing…", comment: "Testing") : NSLocalizedString("Test", comment: "Test"), isDisabled: isTesting || username.isEmpty || appPassword.isEmpty) {
					testConnection()
				}
				RillinkPrimaryButton(title: NSLocalizedString("Connect", comment: "Connect"), isDisabled: username.isEmpty || appPassword.isEmpty) {
					connectMailbox()
				}
			}
			.padding(.top, 4)
		}
		.padding(14)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color(nsColor: DesignTokens.Colors.surfaceListPane))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.stroke(Color(nsColor: DesignTokens.Colors.borderHairline), lineWidth: 1)
		)
	}

	private var connectedMailboxSection: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(alignment: .center, spacing: 12) {
				HStack(spacing: 8) {
					Text(username)
						.font(.system(size: 13, weight: .semibold))
						.foregroundStyle(Color(nsColor: DesignTokens.Colors.textPrimary))
					Text(NSLocalizedString("Connected", comment: "Connected badge"))
						.font(.system(size: 11, weight: .medium))
						.foregroundStyle(Color(nsColor: DesignTokens.Colors.semanticArchive))
						.padding(.horizontal, 8)
						.padding(.vertical, 2)
						.background(Capsule(style: .continuous).fill(Color(nsColor: DesignTokens.Colors.surfaceSelection)))
				}
				Spacer(minLength: 8)
				RillinkGhostButton(title: NSLocalizedString("Edit", comment: "Edit mailbox")) {
					withAnimation(.easeOut(duration: 0.16)) {
						isShowingSetupForm = true
					}
				}
				RillinkDangerGhostButton(title: NSLocalizedString("Remove", comment: "Remove mailbox")) {
					removeMailbox()
				}
			}
			.padding(.horizontal, 13)
			.padding(.vertical, 11)
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(Color(nsColor: DesignTokens.Colors.surfaceCanvas))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.stroke(Color(nsColor: DesignTokens.Colors.borderHairline), lineWidth: 1)
			)
			.padding(.bottom, 6)

			RillinkSettingsRow(title: NSLocalizedString("Sync period", comment: "Sync period row")) {
				RillinkSettingsDropdown(
					selection: $syncPeriod,
					options: IMAPSyncPeriod.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: syncPeriod) { _, _ in
					persistSilently()
				}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Auto-sync when refreshing feeds", comment: "Auto sync mail row"),
				showsDivider: false
			) {
				HStack(spacing: 8) {
					RillinkGhostButton(title: isSyncing ? NSLocalizedString("Syncing…", comment: "Syncing") : NSLocalizedString("Sync Now", comment: "Sync Now"), isDisabled: isSyncing) {
						syncNow()
					}
					RillinkToggleSwitch(isOn: $autoSyncOnRefresh)
						.onChange(of: autoSyncOnRefresh) { _, _ in
							persistSilently()
						}
				}
			}
		}
	}

	private var connectedMetaSummary: String {
		var parts = ["\(host):\(portText)", "Label: \(mailbox)"]
		let trimmedFilter = recipientFilter.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmedFilter.isEmpty {
			parts.append("Filter: \(trimmedFilter)")
		}
		return parts.joined(separator: " · ")
	}

	private func buildConfig(enabled: Bool) -> IMAPNewsletterConfig {
		let existing = NewsletterSyncManager.shared.config
		let parsedPort = UInt16(portText.filter(\.isNumber)) ?? 993
		let cleanedHost = IMAPInputSanitizer.sanitizeHost(host)
		let cleanedUsername = IMAPInputSanitizer.sanitizeEmailAddress(username)
		let cleanedFilter = IMAPInputSanitizer.sanitizeEmailAddress(recipientFilter)
		let trimmedMailbox = mailbox.trimmingCharacters(in: .whitespacesAndNewlines)
		return IMAPNewsletterConfig(
			isEnabled: enabled,
			host: cleanedHost,
			port: parsedPort,
			username: cleanedUsername,
			recipientFilter: cleanedFilter.isEmpty ? nil : cleanedFilter,
			mailbox: trimmedMailbox.isEmpty ? "INBOX" : trimmedMailbox,
			initialSyncDays: syncPeriod.rawValue,
			maxMessagesPerSync: existing.maxMessagesPerSync,
			markAsReadOnServer: existing.markAsReadOnServer,
			autoSyncOnRefresh: autoSyncOnRefresh
		)
	}

	private func persistSilently() {
		guard !isReloadingFromStore else {
			return
		}
		let cfg = buildConfig(enabled: isEnabled)
		guard cfg != NewsletterSyncManager.shared.config else {
			return
		}
		let cleanedPass = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
		try? NewsletterSyncManager.shared.saveConfiguration(cfg, appPassword: cleanedPass.isEmpty ? nil : cleanedPass)
	}

	private func connectMailbox() {
		feedbackText = nil
		let cfg = buildConfig(enabled: true)
		let cleanedPass = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
		do {
			try NewsletterSyncManager.shared.saveConfiguration(cfg, appPassword: cleanedPass)
			isEnabled = true
			host = cfg.host
			portText = String(cfg.port)
			username = cfg.username
			mailbox = cfg.mailbox
			recipientFilter = cfg.recipientFilter ?? ""
			isShowingSetupForm = false
			feedbackIsError = false
			feedbackText = NSLocalizedString("Mailbox connected.", comment: "Mailbox connected feedback")
		} catch {
			feedbackIsError = true
			feedbackText = error.localizedDescription
		}
	}

	private func testConnection() {
		feedbackText = nil
		let cfg = buildConfig(enabled: true)
		let cleanedPass = IMAPInputSanitizer.sanitizeAppPassword(appPassword)
		isTesting = true
		Task {
			defer { isTesting = false }
			do {
				let mailboxes = try await NewsletterSyncManager.shared.testConnection(config: cfg, appPassword: cleanedPass)
				feedbackIsError = false
				feedbackText = String(format: NSLocalizedString("Connected! Found %d mailboxes/labels.", comment: "IMAP connected"), mailboxes.count)
			} catch {
				feedbackIsError = true
				feedbackText = error.localizedDescription
			}
		}
	}

	private func syncNow() {
		feedbackText = nil
		isSyncing = true
		Task {
			defer { isSyncing = false }
			do {
				let count = try await NewsletterSyncManager.shared.syncNow()
				feedbackIsError = false
				feedbackText = String(format: NSLocalizedString("Synced %d new newsletter articles.", comment: "Sync finished"), count)
			} catch {
				feedbackIsError = true
				feedbackText = error.localizedDescription
			}
		}
	}

	private func removeMailbox() {
		NewsletterSyncManager.shared.disconnectMailbox()
		isEnabled = false
		username = ""
		appPassword = ""
		recipientFilter = ""
		mailbox = "INBOX"
		isShowingSetupForm = false
		feedbackIsError = false
		feedbackText = NSLocalizedString("Mailbox removed. Emails on your mail server were not affected.", comment: "Mailbox removed feedback")
	}

	private func reloadFromStore() {
		isReloadingFromStore = true
		let cfg = NewsletterSyncManager.shared.config
		isEnabled = cfg.isEnabled
		selectedPreset = IMAPServerPreset.matching(host: cfg.host, port: cfg.port)
		host = cfg.host.isEmpty ? "imap.gmail.com" : cfg.host
		portText = String(cfg.port)
		username = cfg.username
		recipientFilter = cfg.recipientFilter ?? ""
		mailbox = cfg.mailbox.isEmpty ? "INBOX" : cfg.mailbox
		syncPeriod = cfg.syncPeriod
		autoSyncOnRefresh = cfg.autoSyncOnRefresh
		if let synced = NewsletterSyncManager.shared.retrieveAppPassword(for: cfg) {
			appPassword = synced
		}
		DispatchQueue.main.async {
			isReloadingFromStore = false
		}
	}
}

// MARK: - 5. Storage Settings (macOS Prototype Style)

struct RillinkStorageSettingsView: View {

	@State private var unreadRetention: ArticleRetentionPeriod
	@State private var readRetention: ArticleRetentionPeriod
	@State private var trashRetention: TrashRetentionPeriod
	@State private var imageCacheMaxMB: Int
	@State private var cloudKitCleanUpInterval: CloudKitAutoCleanUpInterval

	@State private var isClearingCache = false
	@State private var isCleaningCloudKit = false
	@State private var feedbackText: String?
	@State private var feedbackIsError = false

	private var hasiCloudAccount: Bool {
		AccountManager.shared.hasiCloudAccount
	}

	init() {
		let manager = StorageRetentionManager.shared
		_unreadRetention = State(initialValue: manager.unreadRetention)
		_readRetention = State(initialValue: manager.readRetention)
		_trashRetention = State(initialValue: TrashRetentionManager.shared.retentionPeriod)
		_imageCacheMaxMB = State(initialValue: manager.imageCacheMaxMegabytes)
		_cloudKitCleanUpInterval = State(initialValue: manager.cloudKitAutoCleanUpInterval)
	}

	var body: some View {
		RillinkSettingsPageContainer {
			RillinkSettingsSectionHeader(title: NSLocalizedString("Article Retention (RSS)", comment: "RSS retention section"))

			RillinkSettingsRow(title: NSLocalizedString("Keep unread articles", comment: "Keep unread row")) {
				RillinkSettingsDropdown(
					selection: $unreadRetention,
					options: ArticleRetentionPeriod.unreadCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: unreadRetention) { _, newValue in
					StorageRetentionManager.shared.unreadRetention = newValue
				}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Keep read articles", comment: "Keep read row"),
				showsDivider: false
			) {
				RillinkSettingsDropdown(
					selection: $readRetention,
					options: ArticleRetentionPeriod.readCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: readRetention) { _, newValue in
					StorageRetentionManager.shared.readRetention = newValue
				}
			}

			RillinkSettingsSectionHeader(
				title: NSLocalizedString("Archive & Trash", comment: "Archive & Trash section"),
				topPadding: 16
			)

			RillinkSettingsRow(title: NSLocalizedString("Archive persistent storage", comment: "Archive persistent row")) {
				Text(NSLocalizedString("Forever", comment: "Forever archive label"))
					.font(.system(size: 12.5, weight: .medium))
					.foregroundStyle(Color(nsColor: DesignTokens.Colors.semanticArchive))
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Auto-delete Trash after", comment: "Auto-delete trash row"),
				showsDivider: false
			) {
				RillinkSettingsDropdown(
					selection: $trashRetention,
					options: TrashRetentionPeriod.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: trashRetention) { _, newValue in
					TrashRetentionManager.shared.retentionPeriod = newValue
				}
			}

			RillinkSettingsSectionHeader(
				title: NSLocalizedString("Local Cache & iCloud Cleanup", comment: "Local cache & iCloud section"),
				topPadding: 16
			)

			RillinkSettingsRow(title: NSLocalizedString("Image cache limit", comment: "Image cache limit row")) {
				HStack(spacing: 8) {
					RillinkSettingsDropdown(
						selection: $imageCacheMaxMB,
						options: StorageRetentionManager.imageCacheSizeOptionsMB.map { .init(value: $0, title: "\($0) MB") }
					)
					.onChange(of: imageCacheMaxMB) { _, newValue in
						StorageRetentionManager.shared.imageCacheMaxMegabytes = newValue
						Task {
							_ = await StorageRetentionManager.shared.applyRetentionPolicyAndCompactNow()
						}
					}

					RillinkGhostButton(title: isClearingCache ? NSLocalizedString("Clearing…", comment: "Clearing") : NSLocalizedString("Clear Cache", comment: "Clear Cache"), isDisabled: isClearingCache) {
						clearCacheNow()
					}
				}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("iCloud auto-cleanup", comment: "iCloud auto-cleanup row"),
				showsDivider: false
			) {
				HStack(spacing: 8) {
					RillinkSettingsDropdown(
						selection: $cloudKitCleanUpInterval,
						options: CloudKitAutoCleanUpInterval.allCases.map { .init(value: $0, title: $0.displayName) }
					)
					.onChange(of: cloudKitCleanUpInterval) { _, newValue in
						StorageRetentionManager.shared.cloudKitAutoCleanUpInterval = newValue
					}

					RillinkGhostButton(title: isCleaningCloudKit ? NSLocalizedString("Cleaning…", comment: "Cleaning") : NSLocalizedString("Clean Now", comment: "Clean Now"), isDisabled: !hasiCloudAccount || isCleaningCloudKit) {
						cleanCloudKitNow()
					}
				}
			}

			if let feedbackText {
				Text(feedbackText)
					.font(.system(size: 11.5))
					.foregroundStyle(feedbackIsError ? Color(nsColor: DesignTokens.Colors.gestureDelete) : Color(nsColor: DesignTokens.Colors.semanticArchive))
					.padding(.top, 10)
			}
		}
	}

	private func clearCacheNow() {
		feedbackText = nil
		isClearingCache = true
		Task {
			defer { isClearingCache = false }
			let removed = await StorageRetentionManager.shared.clearLocalImageAndWebCacheNow()
			feedbackIsError = false
			feedbackText = String(format: NSLocalizedString("Cleared %d cached article images and temporary web cache.", comment: "Clear cache finished"), removed)
		}
	}

	private func cleanCloudKitNow() {
		feedbackText = nil
		isCleaningCloudKit = true
		Task {
			defer { isCleaningCloudKit = false }
			do {
				let deleted = try await StorageRetentionManager.shared.runCloudKitCleanUpNow()
				feedbackIsError = false
				if deleted == 0 {
					feedbackText = NSLocalizedString("iCloud storage is already clean.", comment: "iCloud cleanup none deleted")
				} else {
					feedbackText = String(format: NSLocalizedString("Cleaned up %d obsolete records from iCloud.", comment: "iCloud cleanup finished"), deleted)
				}
			} catch {
				feedbackIsError = true
				feedbackText = error.localizedDescription
			}
		}
	}
}

// MARK: - 6. Advanced Settings

struct RillinkAdvancedSettingsView: View {

	let onImportOPML: () -> Void
	let onExportOPML: () -> Void

	@State private var allowJavaScript: Bool
	@State private var enableWebInspector: Bool

	init(onImportOPML: @escaping () -> Void, onExportOPML: @escaping () -> Void) {
		self.onImportOPML = onImportOPML
		self.onExportOPML = onExportOPML
		_allowJavaScript = State(initialValue: AppDefaults.isArticleContentJavascriptEnabled)
		_enableWebInspector = State(initialValue: AppDefaults.webInspectorEnabled)
	}

	var body: some View {
		RillinkSettingsPageContainer {
			RillinkSettingsSectionHeader(title: NSLocalizedString("Article Rendering & Diagnostics", comment: "Advanced section"))

			RillinkSettingsRow(title: NSLocalizedString("Allow JavaScript in articles", comment: "Allow JS row")) {
				RillinkToggleSwitch(isOn: $allowJavaScript)
					.onChange(of: allowJavaScript) { _, newValue in
						AppDefaults.isArticleContentJavascriptEnabled = newValue
					}
			}

			RillinkSettingsRow(title: NSLocalizedString("Enable Web Inspector", comment: "Web inspector row")) {
				RillinkToggleSwitch(isOn: $enableWebInspector)
					.onChange(of: enableWebInspector) { _, newValue in
						AppDefaults.webInspectorEnabled = newValue
						if !newValue {
							AppDefaults.webInspectorStartsAttached = false
						}
						NotificationCenter.default.post(name: .WebInspectorEnabledDidChange, object: newValue)
					}
			}

			RillinkSettingsRow(title: NSLocalizedString("OPML Subscriptions", comment: "OPML subscriptions row")) {
				HStack(spacing: 6) {
					RillinkGhostButton(title: NSLocalizedString("Import…", comment: "Import OPML")) {
						onImportOPML()
					}
					RillinkGhostButton(title: NSLocalizedString("Export…", comment: "Export OPML")) {
						onExportOPML()
					}
				}
			}

			RillinkSettingsRow(
				title: NSLocalizedString("Crash logs", comment: "Crash logs row"),
				showsDivider: false
			) {
				RillinkGhostButton(title: NSLocalizedString("Open Folder…", comment: "Open crash logs folder")) {
					CrashReporter.openCrashLogsFolder()
				}
			}
		}
	}
}
