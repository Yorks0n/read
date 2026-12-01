//
//  PreferencesWindowController.swift
//  NetNewsWire
//
//  Rillink V1.0 Settings modal: integrated prototype header + 6 tabs,
//  real blurred & dimmed click-to-dismiss main-window backdrop, disabled min/zoom traffic lights, and Esc dismissal.
//

import AppKit
import CoreImage
import SwiftUI
import Account
import RSCore

private struct PreferencesTabSpec {

	let identifier: String
	let name: String
	let symbolName: String
	let preferredBodyHeight: CGFloat
	let makeViewController: @MainActor () -> NSViewController
}

private final class PreferencesHostingViewController<Content: View>: NSHostingController<Content> {

	private let initialContentSize: NSSize

	init(rootView: Content, preferredSize: NSSize) {
		self.initialContentSize = preferredSize
		super.init(rootView: rootView)
		self.sizingOptions = []
		self.preferredContentSize = preferredSize
	}

	@MainActor @preconcurrency required dynamic init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.frame = NSRect(origin: .zero, size: initialContentSize)
	}
}

final class PreferencesWindow: NSPanel {

	override var canBecomeKey: Bool {
		true
	}

	override var canBecomeMain: Bool {
		false
	}

	override func sendEvent(_ event: NSEvent) {
		if event.type == .leftMouseDown {
			RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: self)
		}
		super.sendEvent(event)
	}

	override func cancelOperation(_ sender: Any?) {
		if RillinkDropdownPresenter.shared.dismiss(ifPresentedIn: self) {
			return
		}
		(windowController as? PreferencesWindowController)?.dismissAnimated()
	}
}

private final class AddAccountsSheetHostingController: NSHostingController<AddAccountsView> {

	override func dismiss(_ sender: Any?) {
		if let sheetWindow = view.window, let parent = sheetWindow.sheetParent {
			parent.endSheet(sheetWindow)
		} else {
			super.dismiss(sender)
		}
	}
}

final class PreferencesWindowController: NSWindowController, NSWindowDelegate {

	private static let windowWidth = CGFloat(680.0)
	private static let headerHeight = CGFloat(100.0)

	private var viewControllers = [String: NSViewController]()
	private var selectedTabIdentifier: String?
	private weak var hostWindow: NSWindow?
	private var blurredHostViews = [NSView]()
	private var backdropView: SettingsModalBackdropView?
	private var escapeKeyMonitor: Any?
	private var outsideClickMonitor: Any?
	private var isDismissing = false

	private let headerView = SettingsHeaderView()
	private let panelContainerView = DynamicSurfaceView(color: DesignTokens.Colors.surfaceCanvas)

	// Account addition sheet support for the Accounts tab
	private var addAccountWindowController: NSWindowController?
	private var addAccountsSheetController: NSHostingController<AddAccountsView>?
	private var inoreaderSetupSheetWindow: NSWindow?

	private lazy var tabSpecs: [PreferencesTabSpec] = [
		PreferencesTabSpec(
			identifier: "General",
			name: NSLocalizedString("General", comment: "Preferences"),
			symbolName: "gearshape",
			preferredBodyHeight: 344.0,
			makeViewController: {
				PreferencesHostingViewController(
					rootView: RillinkGeneralSettingsView(),
					preferredSize: NSSize(width: Self.windowWidth, height: 344.0)
				)
			}
		),
		PreferencesTabSpec(
			identifier: "Appearance",
			name: NSLocalizedString("Appearance", comment: "Preferences"),
			symbolName: "circle.lefthalf.filled",
			preferredBodyHeight: 268.0,
			makeViewController: {
				PreferencesHostingViewController(
					rootView: RillinkAppearanceSettingsView(),
					preferredSize: NSSize(width: Self.windowWidth, height: 268.0)
				)
			}
		),
		PreferencesTabSpec(
			identifier: "Translation",
			name: NSLocalizedString("Translation", comment: "Preferences"),
			symbolName: "translate",
			preferredBodyHeight: 468.0,
			makeViewController: {
				PreferencesHostingViewController(
					rootView: TranslationSettingsView(),
					preferredSize: NSSize(width: Self.windowWidth, height: 468.0)
				)
			}
		),
		PreferencesTabSpec(
			identifier: "Accounts",
			name: NSLocalizedString("Accounts", comment: "Preferences"),
			symbolName: "person",
			preferredBodyHeight: 244.0,
			makeViewController: { [weak self] in
				PreferencesHostingViewController(
					rootView: RillinkAccountsSettingsView(
						onAddAccount: { self?.presentAddAccountSheet() },
						onRequestDeleteAccount: { account in self?.confirmAndDeleteAccount(account) }
					),
					preferredSize: NSSize(width: Self.windowWidth, height: 244.0)
				)
			}
		),
		PreferencesTabSpec(
			identifier: "Newsletters",
			name: NSLocalizedString("Inbox & Mail", comment: "Preferences"),
			symbolName: "envelope",
			preferredBodyHeight: 396.0,
			makeViewController: {
				PreferencesHostingViewController(
					rootView: RillinkInboxMailSettingsView(),
					preferredSize: NSSize(width: Self.windowWidth, height: 396.0)
				)
			}
		),
		PreferencesTabSpec(
			identifier: "Storage",
			name: NSLocalizedString("Storage", comment: "Preferences"),
			symbolName: "server.rack",
			preferredBodyHeight: 376.0,
			makeViewController: {
				PreferencesHostingViewController(
					rootView: RillinkStorageSettingsView(),
					preferredSize: NSSize(width: Self.windowWidth, height: 376.0)
				)
			}
		),
		PreferencesTabSpec(
			identifier: "Advanced",
			name: NSLocalizedString("Advanced", comment: "Preferences"),
			symbolName: "chevron.left.forwardslash.chevron.right",
			preferredBodyHeight: 232.0,
			makeViewController: { [weak self] in
				PreferencesHostingViewController(
					rootView: RillinkAdvancedSettingsView(
						onImportOPML: {
							self?.dismissAnimated {
								NSApp.sendAction(#selector(AppDelegate.importOPMLFromFile(_:)), to: nil, from: nil)
							}
						},
						onExportOPML: {
							self?.dismissAnimated {
								NSApp.sendAction(#selector(AppDelegate.exportOPML(_:)), to: nil, from: nil)
							}
						}
					),
					preferredSize: NSSize(width: Self.windowWidth, height: 232.0)
				)
			}
		)
	]

	convenience init() {
		self.init(windowNibName: "PreferencesWindow")
	}

	override func windowDidLoad() {
		guard let window, let contentView = window.contentView, let firstSpec = tabSpecs.first else {
			return
		}

		window.delegate = self
		window.toolbar = nil
		window.styleMask = [.titled, .closable, .fullSizeContentView]
		window.titlebarAppearsTransparent = true
		window.titleVisibility = .hidden
		window.isMovableByWindowBackground = false
		window.collectionBehavior = [.fullScreenNone]
		window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
		window.standardWindowButton(.zoomButton)?.isEnabled = false
		window.hasShadow = false
		window.backgroundColor = DesignTokens.Colors.surfaceCanvas
		window.autorecalculatesKeyViewLoop = true
		window.initialFirstResponder = nil

		headerView.translatesAutoresizingMaskIntoConstraints = false
		headerView.configure(
			tabs: tabSpecs.map { ($0.identifier, $0.name, $0.symbolName) },
			onSelectTab: { [weak self] identifier, fromKeyboard in
				guard let self, let spec = self.tabSpec(for: identifier) else {
					return
				}
				self.switchToView(for: spec, animated: true, preserveKeyboardFocusOnTab: fromKeyboard)
			},
			onFocusContent: { [weak self] in
				self?.focusFirstControlInActivePanel()
			}
		)

		panelContainerView.translatesAutoresizingMaskIntoConstraints = false

		contentView.addSubview(headerView)
		contentView.addSubview(panelContainerView)

		NSLayoutConstraint.activate([
			headerView.topAnchor.constraint(equalTo: contentView.topAnchor),
			headerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			headerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			headerView.heightAnchor.constraint(equalToConstant: Self.headerHeight),

			panelContainerView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
			panelContainerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			panelContainerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			panelContainerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
		])

		switchToView(for: firstSpec, animated: false)
		window.center()
	}

	override func showWindow(_ sender: Any?) {
		guard let window else {
			return
		}

		configureWindowChrome(window)
		RillinkDropdownPresenter.shared.dismiss(animated: false)

		if window.isVisible && !isDismissing {
			window.makeKeyAndOrderFront(sender)
			return
		}
		isDismissing = false
		window.makeFirstResponder(nil)
		headerView.resetTransientPointerStates()

		let targetHost = resolveHostWindow(excluding: window)
		detachBackdropImmediate()

		if let targetHost, let hostContentView = targetHost.contentView {
			hostWindow = targetHost
			positionWindow(window, centeredIn: targetHost)

			// Apply real hardware Gaussian blur to all underlying views in the main window.
			let targetSubviews = hostContentView.subviews.filter { !($0 is SettingsModalBackdropView) }
			blurredHostViews = targetSubviews
			applyBlurToHostViews(targetSubviews, animated: !Motion.reduceMotion)

			let backdrop = SettingsModalBackdropView()
			backdrop.translatesAutoresizingMaskIntoConstraints = false
			backdrop.alphaValue = 0.0
			backdrop.onOutsideClick = { [weak self] in
				self?.dismissAnimated()
			}
			hostContentView.addSubview(backdrop, positioned: .above, relativeTo: nil)
			NSLayoutConstraint.activate([
				backdrop.topAnchor.constraint(equalTo: hostContentView.topAnchor),
				backdrop.bottomAnchor.constraint(equalTo: hostContentView.bottomAnchor),
				backdrop.leadingAnchor.constraint(equalTo: hostContentView.leadingAnchor),
				backdrop.trailingAnchor.constraint(equalTo: hostContentView.trailingAnchor)
			])
			backdropView = backdrop

			window.alphaValue = Motion.reduceMotion ? 1.0 : 0.0
			targetHost.addChildWindow(window, ordered: .above)
			window.makeKeyAndOrderFront(sender)

			if Motion.reduceMotion {
				backdrop.alphaValue = 1.0
				window.alphaValue = 1.0
			} else {
				Motion.animate(duration: 0.20, timingFunction: Motion.easeOut) {
					backdrop.animator().alphaValue = 1.0
					window.animator().alphaValue = 1.0
				}
			}
		} else {
			window.alphaValue = 1.0
			window.center()
			window.makeKeyAndOrderFront(sender)
		}

		window.recalculateKeyViewLoop()
		installEscapeKeyMonitor()
	}

	func dismissAnimated(completion: (() -> Void)? = nil) {
		guard let window, !isDismissing else {
			completion?()
			return
		}
		isDismissing = true
		removeEscapeKeyMonitor()
		RillinkDropdownPresenter.shared.dismiss(animated: false)
		window.makeFirstResponder(nil)
		headerView.resetTransientPointerStates()

		let finishDismiss = { [weak self] in
			guard let self else {
				completion?()
				return
			}
			let previousHost = self.hostWindow
			if let previousHost, let settingsWindow = self.window {
				previousHost.removeChildWindow(settingsWindow)
			}
			self.clearBlurFromHostViewsImmediate()
			self.backdropView?.removeFromSuperview()
			self.backdropView = nil
			self.hostWindow = nil
			self.window?.orderOut(nil)
			self.window?.alphaValue = 1.0
			previousHost?.makeKey()
			self.isDismissing = false
			completion?()
		}

		if Motion.reduceMotion {
			finishDismiss()
			return
		}

		animateOutBlurFromHostViews()
		let currentBackdrop = backdropView
		Motion.animate(duration: 0.16, timingFunction: Motion.easeOut, animations: {
			window.animator().alphaValue = 0.0
			currentBackdrop?.animator().alphaValue = 0.0
		}, completion: {
			finishDismiss()
		})
	}

	func selectTab(identifier rawIdentifier: String) {
		guard let spec = tabSpec(for: rawIdentifier) else {
			return
		}
		_ = window
		switchToView(for: spec, animated: window?.isVisible ?? false)
	}

	// MARK: NSWindowDelegate

	func windowShouldClose(_ sender: NSWindow) -> Bool {
		if isDismissing {
			return true
		}
		dismissAnimated()
		return false
	}

	func windowWillClose(_ notification: Notification) {
		removeEscapeKeyMonitor()
		RillinkDropdownPresenter.shared.dismiss(animated: false)
		window?.makeFirstResponder(nil)
		headerView.resetTransientPointerStates()
		detachBackdropImmediate()
		isDismissing = false
	}

	func windowDidResignKey(_ notification: Notification) {
		if let window {
			_ = RillinkDropdownPresenter.shared.dismiss(ifPresentedIn: window)
		}
		headerView.resetTransientPointerStates()
	}

	func windowDidBecomeKey(_ notification: Notification) {
		window?.recalculateKeyViewLoop()
	}
}

// MARK: - Private Presentation & Tab Switching

private extension PreferencesWindowController {

	var currentPanelView: NSView? {
		panelContainerView.subviews.first
	}

	func configureWindowChrome(_ window: NSWindow) {
		window.styleMask = [.titled, .closable, .fullSizeContentView]
		window.titlebarAppearsTransparent = true
		window.titleVisibility = .hidden
		window.collectionBehavior = [.fullScreenNone]
		window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
		window.standardWindowButton(.zoomButton)?.isEnabled = false
		window.hasShadow = false
		if let panel = window as? NSPanel {
			panel.isFloatingPanel = false
			panel.becomesKeyOnlyIfNeeded = false
			panel.hidesOnDeactivate = false
		}
	}

	func tabSpec(for identifier: String) -> PreferencesTabSpec? {
		tabSpecs.first { $0.identifier == identifier }
	}

	func switchToView(for spec: PreferencesTabSpec, animated: Bool, preserveKeyboardFocusOnTab: Bool = false) {
		guard let window else {
			return
		}

		_ = RillinkDropdownPresenter.shared.dismiss(ifPresentedIn: window)

		let newViewController = viewController(for: spec)
		let newView = newViewController.view
		if newView === currentPanelView {
			if preserveKeyboardFocusOnTab {
				headerView.focusTab(spec.identifier, in: window)
			}
			return
		}

		let shouldKeepFocusOnTab = preserveKeyboardFocusOnTab || headerView.containsFirstResponder(window.firstResponder)

		window.title = spec.name
		selectedTabIdentifier = spec.identifier
		headerView.setTitle(spec.name)
		headerView.setSelectedTab(spec.identifier, animated: animated)

		if animated && !Motion.reduceMotion {
			Motion.crossfade(panelContainerView, duration: 0.15)
		}

		// End any editing / stale focus in the outgoing settings page before detaching it.
		if !shouldKeepFocusOnTab {
			window.makeFirstResponder(nil)
		}

		currentPanelView?.removeFromSuperview()
		resizeWindow(bodyHeight: spec.preferredBodyHeight, animated: animated)

		newView.translatesAutoresizingMaskIntoConstraints = false
		panelContainerView.addSubview(newView)
		NSLayoutConstraint.activate([
			newView.topAnchor.constraint(equalTo: panelContainerView.topAnchor),
			newView.bottomAnchor.constraint(equalTo: panelContainerView.bottomAnchor),
			newView.leadingAnchor.constraint(equalTo: panelContainerView.leadingAnchor),
			newView.trailingAnchor.constraint(equalTo: panelContainerView.trailingAnchor)
		])

		// Rebuild the native AppKit key-view loop for the newly installed page.
		// Never call `window.makeFirstResponder(newView)` here — forcing NSHostingView to become
		// first responder causes SwiftUI to immediately paint an unwanted focus ring on a random control.
		window.recalculateKeyViewLoop()
		if shouldKeepFocusOnTab {
			headerView.focusTab(spec.identifier, in: window)
		} else {
			window.makeFirstResponder(nil)
		}
	}

	func focusFirstControlInActivePanel() {
		guard let window, let panelView = currentPanelView else {
			return
		}
		window.recalculateKeyViewLoop()
		if let firstKeyView = firstFocusableDescendant(in: panelView) {
			window.makeFirstResponder(firstKeyView)
		}
	}

	func firstFocusableDescendant(in view: NSView) -> NSView? {
		guard !view.isHidden else {
			return nil
		}
		if view.canBecomeKeyView {
			return view
		}
		for subview in view.subviews {
			if let match = firstFocusableDescendant(in: subview) {
				return match
			}
		}
		return nil
	}

	func viewController(for spec: PreferencesTabSpec) -> NSViewController {
		if let cached = viewControllers[spec.identifier] {
			return cached
		}
		let vc = spec.makeViewController()
		viewControllers[spec.identifier] = vc
		return vc
	}

	func resizeWindow(bodyHeight: CGFloat, animated: Bool) {
		guard let window else {
			return
		}

		let totalDesiredHeight = Self.headerHeight + bodyHeight
		let visibleScreenFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
		let maxWindowHeight = visibleScreenFrame.map { max(360.0, $0.height - 64.0) } ?? totalDesiredHeight
		let clampedHeight = min(totalDesiredHeight, maxWindowHeight)

		let currentFrame = window.frame
		var updatedFrame = NSRect(
			x: currentFrame.origin.x,
			y: currentFrame.maxY - clampedHeight,
			width: Self.windowWidth,
			height: clampedHeight
		)
		if let hostWindow {
			updatedFrame.origin.x = round(hostWindow.frame.midX - updatedFrame.width / 2.0)
		}
		if let visibleScreenFrame {
			updatedFrame.origin.x = max(visibleScreenFrame.minX + 16.0, min(updatedFrame.origin.x, visibleScreenFrame.maxX - updatedFrame.width - 16.0))
			updatedFrame.origin.y = max(visibleScreenFrame.minY + 16.0, min(updatedFrame.origin.y, visibleScreenFrame.maxY - updatedFrame.height - 16.0))
		}

		if currentFrame != updatedFrame {
			window.setFrame(updatedFrame, display: true, animate: animated && !Motion.reduceMotion)
		}
	}

	func resolveHostWindow(excluding settingsWindow: NSWindow) -> NSWindow? {
		if let mainWindow = NSApp.mainWindow,
		   mainWindow !== settingsWindow,
		   mainWindow.isVisible,
		   mainWindow.windowController is MainWindowController {
			return mainWindow
		}
		return NSApp.windows.first { candidate in
			candidate !== settingsWindow && candidate.isVisible && candidate.windowController is MainWindowController
		}
	}

	func positionWindow(_ settingsWindow: NSWindow, centeredIn hostWindow: NSWindow) {
		let hostFrame = hostWindow.frame
		var frame = settingsWindow.frame
		frame.size.width = Self.windowWidth
		frame.origin.x = round(hostFrame.midX - frame.width / 2.0)
		frame.origin.y = round(hostFrame.midY - frame.height / 2.0)
		if let visibleFrame = hostWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
			frame.origin.x = max(visibleFrame.minX + 16.0, min(frame.origin.x, visibleFrame.maxX - frame.width - 16.0))
			frame.origin.y = max(visibleFrame.minY + 16.0, min(frame.origin.y, visibleFrame.maxY - frame.height - 16.0))
		}
		settingsWindow.setFrame(frame, display: false)
	}

	func applyBlurToHostViews(_ views: [NSView], animated: Bool) {
		if let hostContentView = hostWindow?.contentView {
			hostContentView.wantsLayer = true
			hostContentView.layer?.masksToBounds = true
		}
		let targetRadius: Double = 5.0
		for targetView in views {
			targetView.wantsLayer = true
			targetView.layer?.masksToBounds = true
			targetView.layerUsesCoreImageFilters = true
			if let blurFilter = CIFilter(name: "CIGaussianBlur") {
				blurFilter.name = "rillinkSettingsBlur"
				blurFilter.setValue(animated ? 0.0 : targetRadius, forKey: kCIInputRadiusKey)
				targetView.contentFilters = [blurFilter]
				if animated, let layer = targetView.layer {
					let anim = CABasicAnimation(keyPath: "filters.rillinkSettingsBlur.inputRadius")
					anim.fromValue = 0.0
					anim.toValue = targetRadius
					anim.duration = 0.20
					anim.timingFunction = Motion.easeOut
					layer.add(anim, forKey: "rillink.settings.blurIn")
					layer.setValue(targetRadius, forKeyPath: "filters.rillinkSettingsBlur.inputRadius")
				}
			}
		}
	}

	func animateOutBlurFromHostViews() {
		for targetView in blurredHostViews {
			guard let layer = targetView.layer else {
				continue
			}
			let currentRadius = (layer.presentation()?.value(forKeyPath: "filters.rillinkSettingsBlur.inputRadius") as? NSNumber)?.doubleValue ?? 5.0
			let anim = CABasicAnimation(keyPath: "filters.rillinkSettingsBlur.inputRadius")
			anim.fromValue = currentRadius
			anim.toValue = 0.0
			anim.duration = 0.16
			anim.timingFunction = Motion.easeOut
			layer.add(anim, forKey: "rillink.settings.blurOut")
			layer.setValue(0.0, forKeyPath: "filters.rillinkSettingsBlur.inputRadius")
		}
	}

	func clearBlurFromHostViewsImmediate() {
		for targetView in blurredHostViews {
			targetView.layer?.removeAnimation(forKey: "rillink.settings.blurIn")
			targetView.layer?.removeAnimation(forKey: "rillink.settings.blurOut")
			targetView.contentFilters = []
			targetView.layerUsesCoreImageFilters = false
		}
		blurredHostViews.removeAll()
	}

	func installEscapeKeyMonitor() {
		removeEscapeKeyMonitor()
		escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard let self,
				  let window = self.window,
				  window.isVisible,
				  !self.isDismissing,
				  !RillinkDropdownPresenter.shared.isShowing,
				  (event.window === window || event.window === self.hostWindow),
				  event.keyCode == 53,
				  window.attachedSheet == nil,
				  (window.childWindows?.isEmpty ?? true) else {
				return event
			}
			self.dismissAnimated()
			return nil
		}

		outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
			guard let self,
				  let window = self.window,
				  window.isVisible,
				  !self.isDismissing,
				  let hostWindow = self.hostWindow,
				  event.window === hostWindow,
				  window.attachedSheet == nil,
				  (window.childWindows?.isEmpty ?? true) else {
				return event
			}
			self.dismissAnimated()
			return nil
		}
	}

	func removeEscapeKeyMonitor() {
		if let monitor = escapeKeyMonitor {
			NSEvent.removeMonitor(monitor)
			escapeKeyMonitor = nil
		}
		if let monitor = outsideClickMonitor {
			NSEvent.removeMonitor(monitor)
			outsideClickMonitor = nil
		}
	}

	func detachBackdropImmediate() {
		if let hostWindow, let settingsWindow = window {
			hostWindow.removeChildWindow(settingsWindow)
		}
		clearBlurFromHostViewsImmediate()
		backdropView?.removeFromSuperview()
		backdropView = nil
		hostWindow = nil
	}

	// MARK: - Accounts Sheet Actions

	func presentAddAccountSheet() {
		guard let window else {
			return
		}
		let controller = AddAccountsSheetHostingController(rootView: AddAccountsView(delegate: self))
		controller.rootView.parent = controller
		addAccountsSheetController = controller
		let sheetWindow = NSWindow(contentViewController: controller)
		sheetWindow.styleMask = [.titled, .closable]
		window.beginSheet(sheetWindow) { [weak self] _ in
			self?.addAccountsSheetController = nil
		}
	}

	func confirmAndDeleteAccount(_ account: Account) {
		guard let window else {
			return
		}
		let accountName = account.nameForDisplay
		let alert = NSAlert()
		alert.alertStyle = .warning
		alert.messageText = String(format: NSLocalizedString("Delete “%@”?", comment: "Delete account alert title"), accountName)
		alert.informativeText = String(format: NSLocalizedString("Are you sure you want to delete the account “%@”? This cannot be undone.", comment: "Delete account alert message"), accountName)
		alert.addButton(withTitle: NSLocalizedString("Delete", comment: "Delete button"))
		alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel button"))

		alert.beginSheetModal(for: window) { result in
			if result == .alertFirstButtonReturn {
				AccountManager.shared.deleteAccount(account)
			}
		}
	}
}

// MARK: - AccountsPreferencesAddAccountDelegate & OAuth

extension PreferencesWindowController: AccountsPreferencesAddAccountDelegate, OAuthAccountAuthorizationOperationDelegate {

	func presentSheetForAccount(_ accountType: AccountType) {
		guard let window else {
			return
		}
		if let attached = window.attachedSheet {
			window.endSheet(attached)
		}

		switch accountType {
		case .onMyMac:
			let wc = AccountsAddLocalWindowController()
			addAccountWindowController = wc
			wc.runSheetOnWindow(window)
		case .cloudKit:
			let wc = AccountsAddCloudKitWindowController()
			addAccountWindowController = wc
			Task { @MainActor in
				_ = await wc.runSheetOnWindow(window)
			}
		case .feedbin:
			let wc = AccountsFeedbinWindowController()
			addAccountWindowController = wc
			wc.runSheetOnWindow(window)
		case .freshRSS, .bazQux, .theOldReader:
			let wc = AccountsReaderAPIWindowController()
			addAccountWindowController = wc
			wc.accountType = accountType
			wc.runSheetOnWindow(window)
		case .inoreader:
			if InoreaderOAuthConfiguration.hasBuiltInCredentials {
				startOAuthAuthorization(for: .inoreader, in: window)
			} else {
				presentInoreaderOAuthSetupSheet(in: window)
			}
		case .feedly:
			startOAuthAuthorization(for: .feedly, in: window)
		case .newsBlur:
			let wc = AccountsNewsBlurWindowController()
			addAccountWindowController = wc
			wc.runSheetOnWindow(window)
		}
	}

	private func presentInoreaderOAuthSetupSheet(in window: NSWindow) {
		let setupView = InoreaderOAuthSetupView(
			isReauthorizing: false,
			onCancel: { [weak self, weak window] in
				if let window, let sheet = self?.inoreaderSetupSheetWindow {
					window.endSheet(sheet, returnCode: .cancel)
				}
			},
			onAuthorize: { [weak self, weak window] in
				if let window, let sheet = self?.inoreaderSetupSheetWindow {
					window.endSheet(sheet, returnCode: .OK)
				}
			}
		)
		let hostingController = NSHostingController(rootView: setupView)
		let panel = NSWindow(contentViewController: hostingController)
		panel.styleMask = [.titled, .closable]
		panel.title = NSLocalizedString("Inoreader OAuth 2.0", comment: "Inoreader OAuth sheet title")
		inoreaderSetupSheetWindow = panel
		window.beginSheet(panel) { [weak self] response in
			self?.inoreaderSetupSheetWindow = nil
			if response == .OK {
				self?.startOAuthAuthorization(for: .inoreader, in: window)
			}
		}
	}

	private func startOAuthAuthorization(for accountType: AccountType, in window: NSWindow) {
		let addAccount = OAuthAccountAuthorizationOperation(accountType: accountType)
		addAccount.delegate = self
		addAccount.presentationAnchor = window
		let alert = NSAlert()
		alert.alertStyle = .informational
		let serviceName = accountType.displayName
		alert.messageText = String(format: NSLocalizedString("Waiting for access to %@", comment: "OAuth waiting title"), serviceName)
		alert.informativeText = String(format: NSLocalizedString("A web browser will open the %@ login for you to authorize access.", comment: "OAuth waiting info"), serviceName)
		alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel"))
		alert.beginSheetModal(for: window) { response in
			if response == .alertFirstButtonReturn {
				addAccount.cancel()
			}
		}
		addAccount.completionBlock = { _ in
			if alert.window.isVisible {
				window.endSheet(alert.window)
			}
		}
		MainThreadOperationQueue.shared.add(addAccount)
	}

	func oauthAccountAuthorizationOperation(_ operation: OAuthAccountAuthorizationOperation, didCreate account: Account) {
		NSApp.activate(ignoringOtherApps: true)
		account.triggerRefreshAll()
	}

	func oauthAccountAuthorizationOperation(_ operation: OAuthAccountAuthorizationOperation, didFailWith error: Error) {
		NSApp.activate(ignoringOtherApps: true)
		window?.presentError(error)
	}
}

// MARK: - Integrated Settings Header (Titlebar + 6 Prototype Tabs)

private final class SettingsHeaderView: NSView {

	private let surfaceView = DynamicSurfaceView(color: DesignTokens.Colors.surfaceSidebar)
	private let titleBarDragView = SettingsHeaderDragView()
	private let titleLabel = NSTextField(labelWithString: "")
	private let tabStack = NSStackView()
	private let bottomHairline = DynamicSurfaceView(color: DesignTokens.Colors.borderHairline)
	private var orderedTabIdentifiers = [String]()
	private var tabButtons = [String: SettingsHeaderTabButton]()
	private var onSelectTabHandler: ((String, Bool) -> Void)?
	private var onFocusContentHandler: (() -> Void)?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	private func commonInit() {
		wantsLayer = true

		surfaceView.translatesAutoresizingMaskIntoConstraints = false
		addSubview(surfaceView)

		titleBarDragView.translatesAutoresizingMaskIntoConstraints = false
		addSubview(titleBarDragView)

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.alignment = .center
		titleLabel.isSelectable = false
		titleBarDragView.addSubview(titleLabel)

		tabStack.translatesAutoresizingMaskIntoConstraints = false
		tabStack.orientation = .horizontal
		tabStack.distribution = .fillEqually
		tabStack.alignment = .centerY
		tabStack.spacing = 4
		addSubview(tabStack)

		bottomHairline.translatesAutoresizingMaskIntoConstraints = false
		addSubview(bottomHairline)

		NSLayoutConstraint.activate([
			surfaceView.topAnchor.constraint(equalTo: topAnchor),
			surfaceView.bottomAnchor.constraint(equalTo: bottomAnchor),
			surfaceView.leadingAnchor.constraint(equalTo: leadingAnchor),
			surfaceView.trailingAnchor.constraint(equalTo: trailingAnchor),

			titleBarDragView.topAnchor.constraint(equalTo: topAnchor),
			titleBarDragView.leadingAnchor.constraint(equalTo: leadingAnchor),
			titleBarDragView.trailingAnchor.constraint(equalTo: trailingAnchor),
			titleBarDragView.heightAnchor.constraint(equalToConstant: 36),

			titleLabel.centerXAnchor.constraint(equalTo: titleBarDragView.centerXAnchor),
			titleLabel.centerYAnchor.constraint(equalTo: titleBarDragView.centerYAnchor),

			tabStack.topAnchor.constraint(equalTo: titleBarDragView.bottomAnchor, constant: 1),
			tabStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
			tabStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
			tabStack.bottomAnchor.constraint(equalTo: bottomHairline.topAnchor, constant: -9),

			bottomHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
			bottomHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
			bottomHairline.bottomAnchor.constraint(equalTo: bottomAnchor),
			bottomHairline.heightAnchor.constraint(equalToConstant: 1)
		])
	}

	func configure(
		tabs: [(id: String, title: String, symbol: String)],
		onSelectTab: @escaping (String, Bool) -> Void,
		onFocusContent: @escaping () -> Void
	) {
		for existing in tabStack.arrangedSubviews {
			tabStack.removeArrangedSubview(existing)
			existing.removeFromSuperview()
		}
		tabButtons.removeAll()
		orderedTabIdentifiers.removeAll()
		onSelectTabHandler = onSelectTab
		onFocusContentHandler = onFocusContent

		for tab in tabs {
			let button = SettingsHeaderTabButton(identifier: tab.id, title: tab.title, symbolName: tab.symbol)
			button.translatesAutoresizingMaskIntoConstraints = false
			button.onActivate = { [weak self] id, fromKeyboard in
				self?.onSelectTabHandler?(id, fromKeyboard)
			}
			button.onMoveFocus = { [weak self] id, delta in
				self?.moveTabSelection(from: id, delta: delta)
			}
			button.onFocusContent = { [weak self] in
				self?.onFocusContentHandler?()
			}
			button.heightAnchor.constraint(equalToConstant: 52).isActive = true
			tabStack.addArrangedSubview(button)
			tabButtons[tab.id] = button
			orderedTabIdentifiers.append(tab.id)
		}
	}

	func setTitle(_ title: String) {
		titleLabel.stringValue = title
	}

	func setSelectedTab(_ identifier: String, animated: Bool) {
		for (id, button) in tabButtons {
			button.setSelected(id == identifier, animated: animated)
		}
	}

	func focusTab(_ identifier: String, in window: NSWindow) {
		guard let button = tabButtons[identifier] else {
			return
		}
		window.makeFirstResponder(button)
	}

	func containsFirstResponder(_ responder: NSResponder?) -> Bool {
		guard let responder else {
			return false
		}
		return tabButtons.values.contains { $0 === responder }
	}

	func resetTransientPointerStates() {
		for button in tabButtons.values {
			button.resetTransientPointerStates(animated: false)
		}
	}

	private func moveTabSelection(from identifier: String, delta: Int) {
		guard let currentIndex = orderedTabIdentifiers.firstIndex(of: identifier), !orderedTabIdentifiers.isEmpty else {
			return
		}
		let count = orderedTabIdentifiers.count
		let nextIndex = (currentIndex + delta + count) % count
		let nextIdentifier = orderedTabIdentifiers[nextIndex]
		onSelectTabHandler?(nextIdentifier, true)
	}
}

private final class SettingsHeaderDragView: NSView {
	override var mouseDownCanMoveWindow: Bool {
		true
	}
}

/// Prototype `.settings-tab`: spacious rounded pill (`8pt` radius), icon + label cleanly centered,
/// native macOS focus ring, full keyboard navigation, and accessibility support.
private final class SettingsHeaderTabButton: RillinkInteractiveButton {

	let tabIdentifier: String
	var onActivate: ((String, Bool) -> Void)?
	var onMoveFocus: ((String, Int) -> Void)?
	var onFocusContent: (() -> Void)?

	private var isTabSelected = false
	private var isTrackingMouseActivation = false

	private let pillLayer = CALayer()
	private let iconView = NSImageView()
	private let titleLabel = NSTextField(labelWithString: "")

	init(identifier: String, title: String, symbolName: String) {
		self.tabIdentifier = identifier
		super.init(frame: .zero)
		commonInit(title: title, symbolName: symbolName)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func commonInit(title: String, symbolName: String) {
		self.title = ""
		self.image = nil
		focusRingShape = .roundedRect(8.0)
		target = self
		action = #selector(handleAction(_:))

		setAccessibilityRole(.radioButton)
		setAccessibilityLabel(title)

		pillLayer.cornerRadius = 8.0
		pillLayer.masksToBounds = true
		layer?.addSublayer(pillLayer)

		iconView.translatesAutoresizingMaskIntoConstraints = false
		iconView.imageScaling = .scaleProportionallyDown
		iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16.5, weight: .regular))
		iconView.setAccessibilityElement(false)
		addSubview(iconView)

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.stringValue = title
		titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
		titleLabel.alignment = .center
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.isSelectable = false
		titleLabel.setAccessibilityElement(false)
		addSubview(titleLabel)

		NSLayoutConstraint.activate([
			iconView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
			iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
			iconView.widthAnchor.constraint(equalToConstant: 19),
			iconView.heightAnchor.constraint(equalToConstant: 19),

			titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
			titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
			titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
			titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
		])

		visualStateDidChange(animated: false)
	}

	func setSelected(_ selected: Bool, animated: Bool) {
		guard isTabSelected != selected else {
			return
		}
		isTabSelected = selected
		visualStateDidChange(animated: animated)
		NSAccessibility.post(element: self, notification: .valueChanged)
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		pillLayer.frame = bounds
		CATransaction.commit()
	}

	override func mouseDown(with event: NSEvent) {
		isTrackingMouseActivation = true
		defer {
			isTrackingMouseActivation = false
		}
		super.mouseDown(with: event)
	}

	override func keyDown(with event: NSEvent) {
		switch event.keyCode {
		case 123: // Left arrow
			onMoveFocus?(tabIdentifier, -1)
		case 124: // Right arrow
			onMoveFocus?(tabIdentifier, 1)
		case 125: // Down arrow
			onFocusContent?()
		case 36, 76: // Return / Enter
			onActivate?(tabIdentifier, true)
		default:
			super.keyDown(with: event)
		}
	}

	@objc private func handleAction(_ sender: Any?) {
		let fromKeyboard = !isTrackingMouseActivation
		onActivate?(tabIdentifier, fromKeyboard)
	}

	override func accessibilityRole() -> NSAccessibility.Role? {
		.radioButton
	}

	override func accessibilityValue() -> Any? {
		NSNumber(value: isTabSelected)
	}

	override func accessibilityPerformPress() -> Bool {
		onActivate?(tabIdentifier, isKeyboardFocused)
		return true
	}

	override func visualStateDidChange(animated: Bool) {
		let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

		let tintColor: NSColor
		if isTabSelected {
			tintColor = DesignTokens.Colors.accentAction
		} else if isPressed || isHovered {
			tintColor = DesignTokens.Colors.textPrimary
		} else {
			tintColor = DesignTokens.Colors.textMetadata
		}

		iconView.contentTintColor = tintColor
		titleLabel.textColor = tintColor
		titleLabel.font = NSFont.systemFont(ofSize: 11, weight: isTabSelected ? .semibold : .medium)

		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bgColor: NSColor
			if isPressed {
				bgColor = isTabSelected
					? DesignTokens.Colors.surfaceSelection.blended(withFraction: isDark ? 0.14 : 0.08, of: isDark ? .white : .black) ?? DesignTokens.Colors.surfaceSelection
					: DesignTokens.Colors.surfaceSelection
			} else if isTabSelected {
				bgColor = DesignTokens.Colors.surfaceSelection
			} else if isHovered {
				bgColor = DesignTokens.Colors.surfaceHover
			} else {
				bgColor = .clear
			}
			Motion.animateHoverLayer(
				pillLayer,
				backgroundColor: bgColor.cgColor,
				animated: animated
			)
		}
	}
}

// MARK: - Blurred & Dimmed Click-to-Dismiss Modal Backdrop

private final class SettingsModalBackdropView: NSView {

	var onOutsideClick: (() -> Void)?

	private let blurView = NSVisualEffectView()
	private let dimView = NSView()

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	private func commonInit() {
		wantsLayer = true

		// Translucent live backdrop blur over out-of-process WKWebView + CoreImage blur on AppKit panes.
		blurView.translatesAutoresizingMaskIntoConstraints = false
		blurView.blendingMode = .withinWindow
		blurView.material = .popover
		blurView.state = .active
		blurView.alphaValue = 0.35
		addSubview(blurView)

		dimView.translatesAutoresizingMaskIntoConstraints = false
		dimView.wantsLayer = true
		addSubview(dimView)

		NSLayoutConstraint.activate([
			blurView.topAnchor.constraint(equalTo: topAnchor),
			blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
			blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
			blurView.trailingAnchor.constraint(equalTo: trailingAnchor),

			dimView.topAnchor.constraint(equalTo: topAnchor),
			dimView.bottomAnchor.constraint(equalTo: bottomAnchor),
			dimView.leadingAnchor.constraint(equalTo: leadingAnchor),
			dimView.trailingAnchor.constraint(equalTo: trailingAnchor)
		])

		applyDimColor()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyDimColor()
	}

	private func applyDimColor() {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
			let scrim = isDark
				? NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.46)
				: NSColor(srgbRed: 15.0 / 255.0, green: 20.0 / 255.0, blue: 30.0 / 255.0, alpha: 0.28)
			dimView.layer?.backgroundColor = scrim.cgColor
		}
	}

	override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
		true
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		bounds.contains(convert(point, from: superview)) ? self : nil
	}

	override func mouseDown(with event: NSEvent) {
		onOutsideClick?()
	}

	override func rightMouseDown(with event: NSEvent) {
		onOutsideClick?()
	}

	override func otherMouseDown(with event: NSEvent) {
		onOutsideClick?()
	}

	override func scrollWheel(with event: NSEvent) {
		// Swallow scrolling behind the active Settings modal.
	}
}
