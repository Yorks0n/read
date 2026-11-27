//
//  DetailViewController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 7/26/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import WebKit
import RSCore
import Articles
import Account
import RSWeb

enum DetailState: Equatable {
	case noSelection
	case multipleSelection
	case loading
	case article(Article, CGFloat?)
	case extracted(Article, ExtractedArticle, CGFloat?)

	var article: Article? {
		switch self {
		case .article(let a, _), .extracted(let a, _, _):
			return a
		default:
			return nil
		}
	}
}

@MainActor protocol DetailViewControllerDelegate: AnyObject {
	func detailViewController(_ detailViewController: DetailViewController, mouseoverLinkDidChange link: String?)
	func detailViewControllerDidRequestManagementMode(_ detailViewController: DetailViewController)
	func detailViewControllerDidRequestToggleFocusMode(_ detailViewController: DetailViewController)
	func detailViewControllerDidRequestToggleRead(_ detailViewController: DetailViewController)
	func detailViewControllerDidRequestToggleArchive(_ detailViewController: DetailViewController)
	func detailViewControllerDidRequestOpenInBrowser(_ detailViewController: DetailViewController)
	func detailViewControllerDidRequestMoveToTrash(_ detailViewController: DetailViewController)
}

final class DetailViewController: NSViewController, WKUIDelegate, NSTextFieldDelegate {

	@IBOutlet var containerView: DetailContainerView!
	@IBOutlet var linkOverlayView: DetailLinkOverlayView!

	weak var delegate: DetailViewControllerDelegate?

	var showsMouseoverLinkOverlay = true {
		didSet {
			if showsMouseoverLinkOverlay != oldValue {
				updateMouseoverLinkOverlay()
			}
		}
	}

	private lazy var regularWebViewController = createWebViewController()
	private var searchWebViewController: DetailWebViewController?
	private lazy var extractionProgressView = DetailExtractionProgressView()
	private let backgroundSurfaceView = DynamicSurfaceView(color: DesignTokens.Colors.surfaceCanvas)
	private let headerBarView = DetailHeaderBarView()
	private let readingProgressTrack = NSView()
	private let readingProgressFill = DynamicSurfaceView(color: DesignTokens.Colors.accentAction)
	private var readingProgressWidthConstraint: NSLayoutConstraint?

	// In-Reader Find bar (`⌘F`)
	private let findBarView = RillinkFloatingCardView(cornerRadius: 10.0)
	private let findField = NSTextField()

	// Lightweight translation status/error toast
	private let translationToastView = RillinkFloatingCardView(cornerRadius: 9.0)
	private let translationToastLabel = NSTextField(wrappingLabelWithString: "")
	private var translationToastDismissWorkItem: DispatchWorkItem?
	private var isExtractingArticle = false
	private var isTranslatingArticle = false

	private(set) var isFindBarVisible = false

	private var typographyPopoverCreated = false
	private var ignoresHorizontalSafeArea = false

	var isTypographyPopoverShown: Bool {
		typographyPopoverCreated && typographyPopover.isShown
	}

	func closeTypographyPopover(in window: NSWindow? = nil) -> Bool {
		guard isTypographyPopoverShown, window == nil || typographyPopover.contentViewController?.view.window === window else {
			return false
		}
		typographyPopover.close()
		return true
	}

	private lazy var typographyPopover: NSPopover = {
		typographyPopoverCreated = true
		let popover = NSPopover()
		popover.behavior = .transient
		popover.contentViewController = ReaderTypographyPopoverViewController()
		return popover
	}()

	var windowState: DetailWindowState {
		currentWebViewController.windowState
	}

	private var currentWebViewController: DetailWebViewController! {
		didSet {
			let webview = currentWebViewController.view
			if containerView.contentView === webview {
				return
			}
			mouseoverLink = nil
			if oldValue != nil {
				Motion.crossfade(containerView, duration: Motion.micro)
			}
			containerView.contentView = webview
			bringOverlaysToFront()
		}
	}

	private var mouseoverLink: String? {
		didSet {
			guard mouseoverLink != oldValue else {
				return
			}
			updateMouseoverLinkOverlay()
			delegate?.detailViewController(self, mouseoverLinkDidChange: mouseoverLink)
		}
	}

	private var currentSourceMode: TimelineSourceMode = .regular {
		didSet {
			currentWebViewController = webViewController(for: currentSourceMode)
			refreshHeaderBarForCurrentArticle()
		}
	}

	private var detailStateForRegular: DetailState = .noSelection {
		didSet {
			webViewController(for: .regular).state = detailStateForRegular
			if currentSourceMode == .regular {
				refreshHeaderBarForCurrentArticle()
				setReadingProgress(0)
			}
		}
	}

	private var detailStateForSearch: DetailState = .noSelection {
		didSet {
			webViewController(for: .search).state = detailStateForSearch
			if currentSourceMode == .search {
				refreshHeaderBarForCurrentArticle()
				setReadingProgress(0)
			}
		}
	}

	convenience init() {
		self.init(nibName: "DetailView", bundle: nil)
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.wantsLayer = true
		view.layer?.backgroundColor = nil

		backgroundSurfaceView.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(backgroundSurfaceView, positioned: .below, relativeTo: view.subviews.first)
		NSLayoutConstraint.activate([
			backgroundSurfaceView.topAnchor.constraint(equalTo: view.topAnchor),
			backgroundSurfaceView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
			backgroundSurfaceView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			backgroundSurfaceView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
		])

		containerView.ignoresHorizontalSafeArea = ignoresHorizontalSafeArea
		currentWebViewController = regularWebViewController
		installReadingProgressBar()
		installHeaderBarView()
		installFindBarView()
		installTranslationToastView()
		installExtractionProgressView()
		updateMouseoverLinkOverlay()
		refreshHeaderBarForCurrentArticle()

		NotificationCenter.default.addObserver(self, selector: #selector(handleStatusesDidChange(_:)), name: .StatusesDidChange, object: nil)
	}

	override func viewDidLayout() {
		super.viewDidLayout()
	}

	// MARK: - API

	func setExtracting(_ isExtracting: Bool) {
		isExtractingArticle = isExtracting
		guard isViewLoaded else {
			return
		}
		extractionProgressView.setAnimating(isExtractingArticle || isTranslatingArticle)
	}

	func setState(_ state: DetailState, mode: TimelineSourceMode) {
		switch mode {
		case .regular:
			detailStateForRegular = state
		case .search:
			detailStateForSearch = state
		}
	}

	func showDetail(for mode: TimelineSourceMode) {
		currentSourceMode = mode
	}

	/// See DetailContainerView.ignoresHorizontalSafeArea.
	func setIgnoresHorizontalSafeArea(_ ignores: Bool) {
		ignoresHorizontalSafeArea = ignores
		guard isViewLoaded else {
			return
		}
		containerView.ignoresHorizontalSafeArea = ignores
	}

	func setFocusMode(_ isFocusMode: Bool) {
		headerBarView.setFocusMode(isFocusMode)
	}

	func setCollectionTitle(_ title: String) {
		headerBarView.setCollectionTitle(title)
	}

	func toggleFindBar() {
		if isFindBarVisible {
			hideFindBar()
		} else {
			showFindBar()
		}
	}

	func showFindBar() {
		let wasHidden = findBarView.isHidden
		isFindBarVisible = true
		findBarView.isHidden = false
		containerView.layoutSubtreeIfNeeded()

		if !Motion.reduceMotion, let layer = findBarView.layer {
			let bounds = findBarView.bounds
			let anchorX = bounds.maxX
			let anchorY = bounds.maxY
			var startTransform = CATransform3DMakeTranslation(anchorX, anchorY + 6.0, 0)
			startTransform = CATransform3DScale(startTransform, 0.96, 0.96, 1.0)
			startTransform = CATransform3DTranslate(startTransform, -anchorX, -anchorY, 0)

			if wasHidden {
				findBarView.alphaValue = 0.0
			}
			layer.removeAllAnimations()
			layer.transform = CATransform3DIdentity

			let transformAnim = CABasicAnimation(keyPath: "transform")
			transformAnim.fromValue = startTransform
			transformAnim.toValue = CATransform3DIdentity
			transformAnim.duration = 0.16
			transformAnim.timingFunction = Motion.easeOut
			layer.add(transformAnim, forKey: "rillink.findbar.open")

			Motion.animate(duration: 0.14, timingFunction: Motion.easeOut) {
				self.findBarView.animator().alphaValue = 1.0
			}
		} else {
			findBarView.alphaValue = 1.0
		}
		view.window?.makeFirstResponder(findField)
	}

	func hideFindBar() {
		guard isFindBarVisible else {
			return
		}
		isFindBarVisible = false
		currentWebViewController.findInPage("")
		// Always resign first responder from findField before hiding so `Esc` immediately works
		// to exit Reading/Focus mode instead of staying trapped in the hidden text editor.
		if let window = view.window,
		   let responder = window.firstResponder as? NSView,
		   responder.isDescendant(of: findBarView) {
			window.makeFirstResponder(currentWebViewController.webView)
		}

		if !Motion.reduceMotion, let layer = findBarView.layer {
			let bounds = findBarView.bounds
			let anchorX = bounds.maxX
			let anchorY = bounds.maxY
			var endTransform = CATransform3DMakeTranslation(anchorX, anchorY + 5.0, 0)
			endTransform = CATransform3DScale(endTransform, 0.97, 0.97, 1.0)
			endTransform = CATransform3DTranslate(endTransform, -anchorX, -anchorY, 0)

			let transformAnim = CABasicAnimation(keyPath: "transform")
			transformAnim.fromValue = layer.presentation()?.transform ?? layer.transform
			transformAnim.toValue = endTransform
			transformAnim.duration = 0.13
			transformAnim.timingFunction = Motion.easeOut
			layer.transform = endTransform
			layer.add(transformAnim, forKey: "rillink.findbar.close")

			Motion.animate(duration: 0.13, timingFunction: Motion.easeOut, animations: {
				self.findBarView.animator().alphaValue = 0.0
			}, completion: { [weak self] in
				guard let self else {
					return
				}
				if !self.isFindBarVisible {
					self.findBarView.isHidden = true
					self.findBarView.layer?.transform = CATransform3DIdentity
				}
			})
		} else {
			findBarView.alphaValue = 0.0
			findBarView.isHidden = true
		}
	}

	func stopMediaPlayback() {
		currentWebViewController.stopMediaPlayback()
	}

	func fetchSelectedHTML(_ completion: @escaping (String?) -> Void) {
		currentWebViewController.fetchSelectedHTML(completion)
	}

	func canScrollDown() async -> Bool {
		await currentWebViewController.canScrollDown()
	}

	func canScrollUp() async -> Bool {
		await currentWebViewController.canScrollUp()
	}

	override func scrollPageDown(_ sender: Any?) {
		currentWebViewController.scrollPageDown(sender)
	}

	override func scrollPageUp(_ sender: Any?) {
		currentWebViewController.scrollPageUp(sender)
	}

	func focus() {
		guard let window = currentWebViewController.webView.window else {
			return
		}
		window.makeFirstResponderUnlessDescendantIsFirstResponder(currentWebViewController.webView)
	}

	// MARK: - Notifications

	@objc private func handleStatusesDidChange(_ notification: Notification) {
		// Update Read/Unread & Archive icons in-place without reloading the WebView (Section 4.2).
		guard let currentArticle = currentWebViewController?.article,
			  let changedIDs = notification.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String>,
			  changedIDs.contains(currentArticle.articleID) else {
			return
		}
		headerBarView.updateStatusIcons(isRead: currentArticle.status.read, isArchived: currentArticle.status.starred)
		currentWebViewController?.translationController.updateArchivedFlag(currentArticle.status.starred)
	}

	// MARK: - NSTextFieldDelegate (In-Reader Find)

	func controlTextDidChange(_ obj: Notification) {
		guard (obj.object as? NSTextField) === findField else {
			return
		}
		currentWebViewController.findInPage(findField.stringValue, backwards: false)
	}

	func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
		guard control === findField else {
			return false
		}
		if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
			hideFindBar()
			return true
		}
		if commandSelector == #selector(NSResponder.insertNewline(_:)) {
			let backwards = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
			currentWebViewController.findInPage(findField.stringValue, backwards: backwards)
			return true
		}
		return false
	}
}

// MARK: - DetailWebViewControllerDelegate

extension DetailViewController: DetailWebViewControllerDelegate {

	func mouseDidEnter(_ detailWebViewController: DetailWebViewController, link: String) {
		guard !link.isEmpty, detailWebViewController === currentWebViewController else {
			return
		}
		mouseoverLink = link
	}

	func mouseDidExit(_ detailWebViewController: DetailWebViewController) {
		guard detailWebViewController === currentWebViewController else {
			return
		}
		mouseoverLink = nil
	}

	func detailWebViewController(_ detailWebViewController: DetailWebViewController, didScrollTo y: CGFloat, progress: CGFloat) {
		guard detailWebViewController === currentWebViewController else {
			return
		}
		setReadingProgress(progress)
		headerBarView.setScrolled(y > 32)
	}

	func detailWebViewController(_ detailWebViewController: DetailWebViewController, translationStateDidChange mode: ArticleTranslationMode, progress: TranslationProgressState) {
		guard detailWebViewController === currentWebViewController else {
			return
		}
		headerBarView.updateTranslationState(mode: mode, progress: progress)
		isTranslatingArticle = progress.isInProgress
		if isViewLoaded {
			extractionProgressView.setAnimating(isExtractingArticle || isTranslatingArticle)
		}
	}

	func detailWebViewController(_ detailWebViewController: DetailWebViewController, didEmitTranslationToast message: String, isError: Bool) {
		guard detailWebViewController === currentWebViewController else {
			return
		}
		showTranslationToast(message: message, isError: isError)
	}
}

// MARK: - Private

private extension DetailViewController {

	func refreshHeaderBarForCurrentArticle() {
		guard isViewLoaded else {
			return
		}
		let activeState = currentSourceMode == .regular ? detailStateForRegular : detailStateForSearch
		headerBarView.update(for: activeState.article)
		if let controller = currentWebViewController?.translationController {
			headerBarView.updateTranslationState(mode: controller.currentMode, progress: controller.progressState)
			isTranslatingArticle = controller.progressState.isInProgress
			extractionProgressView.setAnimating(isExtractingArticle || isTranslatingArticle)
		}
		headerBarView.setScrolled(false)
	}

	func setReadingProgress(_ progress: CGFloat) {
		let clamped = min(max(progress, 0.0), 1.0)
		let totalWidth = containerView.bounds.width
		readingProgressWidthConstraint?.constant = floor(totalWidth * clamped)
		readingProgressTrack.isHidden = (clamped <= 0.002)
	}

	func bringOverlaysToFront() {
		for overlay in [headerBarView, findBarView, translationToastView, readingProgressTrack, extractionProgressView, linkOverlayView] {
			guard let overlay, overlay.superview === containerView else {
				continue
			}
			containerView.addSubview(overlay, positioned: .above, relativeTo: nil)
		}
	}

	func installHeaderBarView() {
		headerBarView.translatesAutoresizingMaskIntoConstraints = false
		headerBarView.onBackToManagement = { [weak self] in
			guard let self else {
				return
			}
			self.delegate?.detailViewControllerDidRequestManagementMode(self)
		}
		headerBarView.onToggleFocusMode = { [weak self] in
			guard let self else {
				return
			}
			self.delegate?.detailViewControllerDidRequestToggleFocusMode(self)
		}
		headerBarView.onToggleRead = { [weak self] in
			guard let self else {
				return
			}
			self.delegate?.detailViewControllerDidRequestToggleRead(self)
		}
		headerBarView.onToggleDefaultTranslation = { [weak self] in
			self?.currentWebViewController?.translationController.toggleDefaultMode()
		}
		headerBarView.onOpenTranslationMenu = { [weak self] anchor in
			self?.presentTranslationModeMenu(relativeTo: anchor)
		}
		headerBarView.onToggleArchive = { [weak self] in
			guard let self else {
				return
			}
			self.delegate?.detailViewControllerDidRequestToggleArchive(self)
		}
		headerBarView.onOpenTypographyPopover = { [weak self] anchor in
			guard let self else {
				return
			}
			if self.typographyPopover.isShown {
				self.typographyPopover.performClose(nil)
			} else {
				self.typographyPopover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
			}
		}
		headerBarView.onFindInArticle = { [weak self] in
			self?.toggleFindBar()
		}
		headerBarView.onOpenInBrowser = { [weak self] in
			guard let self else {
				return
			}
			self.delegate?.detailViewControllerDidRequestOpenInBrowser(self)
		}
		headerBarView.onMoveToTrash = { [weak self] in
			guard let self else {
				return
			}
			self.delegate?.detailViewControllerDidRequestMoveToTrash(self)
		}

		containerView.addSubview(headerBarView)
		NSLayoutConstraint.activate([
			headerBarView.topAnchor.constraint(equalTo: containerView.topAnchor),
			headerBarView.leadingAnchor.constraint(equalTo: containerView.horizontalContentGuide.leadingAnchor),
			headerBarView.trailingAnchor.constraint(equalTo: containerView.horizontalContentGuide.trailingAnchor)
		])
	}

	func installReadingProgressBar() {
		readingProgressTrack.translatesAutoresizingMaskIntoConstraints = false
		readingProgressTrack.wantsLayer = true
		readingProgressTrack.layer?.backgroundColor = NSColor.clear.cgColor
		readingProgressTrack.isHidden = true

		readingProgressFill.translatesAutoresizingMaskIntoConstraints = false
		readingProgressTrack.addSubview(readingProgressFill)

		containerView.addSubview(readingProgressTrack)
		let widthConstraint = readingProgressFill.widthAnchor.constraint(equalToConstant: 0)
		readingProgressWidthConstraint = widthConstraint

		NSLayoutConstraint.activate([
			readingProgressTrack.topAnchor.constraint(equalTo: containerView.topAnchor),
			readingProgressTrack.leadingAnchor.constraint(equalTo: containerView.horizontalContentGuide.leadingAnchor),
			readingProgressTrack.trailingAnchor.constraint(equalTo: containerView.horizontalContentGuide.trailingAnchor),
			readingProgressTrack.heightAnchor.constraint(equalToConstant: 2.0),

			readingProgressFill.topAnchor.constraint(equalTo: readingProgressTrack.topAnchor),
			readingProgressFill.bottomAnchor.constraint(equalTo: readingProgressTrack.bottomAnchor),
			readingProgressFill.leadingAnchor.constraint(equalTo: readingProgressTrack.leadingAnchor),
			widthConstraint
		])
	}

	func installFindBarView() {
		findBarView.translatesAutoresizingMaskIntoConstraints = false
		findBarView.isHidden = true
		findBarView.alphaValue = 0.0

		let searchIcon = NSImageView()
		searchIcon.translatesAutoresizingMaskIntoConstraints = false
		searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.0, weight: .medium))
		searchIcon.contentTintColor = DesignTokens.Colors.textMetadata

		findField.translatesAutoresizingMaskIntoConstraints = false
		findField.placeholderString = NSLocalizedString("Find in article…", comment: "In-reader find placeholder")
		findField.font = NSFont.systemFont(ofSize: 12.5)
		findField.textColor = DesignTokens.Colors.textPrimary
		findField.isBordered = false
		findField.drawsBackground = false
		findField.focusRingType = .none
		findField.delegate = self

		let prevButton = FindBarHoverButton(symbol: "chevron.up", tooltip: NSLocalizedString("Previous Match", comment: "Find previous"), target: self, action: #selector(findPreviousClicked(_:)))
		let nextButton = FindBarHoverButton(symbol: "chevron.down", tooltip: NSLocalizedString("Next Match", comment: "Find next"), target: self, action: #selector(findNextClicked(_:)))
		let closeButton = FindBarHoverButton(symbol: "xmark", tooltip: NSLocalizedString("Close (Esc)", comment: "Find close"), target: self, action: #selector(closeFindClicked(_:)))

		let stack = NSStackView(views: [searchIcon, findField, prevButton, nextButton, closeButton])
		stack.translatesAutoresizingMaskIntoConstraints = false
		stack.orientation = .horizontal
		stack.alignment = .centerY
		stack.spacing = 6
		findBarView.contentContainer.addSubview(stack)
		containerView.addSubview(findBarView)

		NSLayoutConstraint.activate([
			findBarView.topAnchor.constraint(equalTo: headerBarView.bottomAnchor, constant: 6),
			findBarView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -16),
			findBarView.widthAnchor.constraint(equalToConstant: 276),
			findBarView.heightAnchor.constraint(equalToConstant: 36),

			stack.leadingAnchor.constraint(equalTo: findBarView.contentContainer.leadingAnchor, constant: 10),
			stack.trailingAnchor.constraint(equalTo: findBarView.contentContainer.trailingAnchor, constant: -8),
			stack.centerYAnchor.constraint(equalTo: findBarView.contentContainer.centerYAnchor),

			searchIcon.widthAnchor.constraint(equalToConstant: 14),
			searchIcon.heightAnchor.constraint(equalToConstant: 14),
			prevButton.widthAnchor.constraint(equalToConstant: 22),
			prevButton.heightAnchor.constraint(equalToConstant: 22),
			nextButton.widthAnchor.constraint(equalToConstant: 22),
			nextButton.heightAnchor.constraint(equalToConstant: 22),
			closeButton.widthAnchor.constraint(equalToConstant: 22),
			closeButton.heightAnchor.constraint(equalToConstant: 22)
		])
	}

	@objc func findPreviousClicked(_ sender: Any?) {
		currentWebViewController.findInPage(findField.stringValue, backwards: true)
	}

	@objc func findNextClicked(_ sender: Any?) {
		currentWebViewController.findInPage(findField.stringValue, backwards: false)
	}

	@objc func closeFindClicked(_ sender: Any?) {
		hideFindBar()
	}

	func presentTranslationModeMenu(relativeTo anchor: NSView) {
		guard let controller = currentWebViewController?.translationController else {
			return
		}
		let currentMode = controller.currentMode
		let progress = controller.progressState

		var items: [RillinkDropdownItem] = ArticleTranslationMode.allCases.map { mode in
			RillinkDropdownItem(
				id: "tx_mode_\(mode.rawValue)",
				title: mode.displayName,
				isSelected: mode == currentMode
			) { [weak controller] in
				controller?.setMode(mode)
			}
		}

		items.append(.separator)

		if progress.isInProgress {
			items.append(RillinkDropdownItem(
				id: "tx_cancel",
				title: NSLocalizedString("Cancel Translation", comment: "Cancel translation menu item"),
				isSelected: false
			) { [weak controller] in
				controller?.cancelTranslation()
			})
		} else {
			items.append(RillinkDropdownItem(
				id: "tx_retranslate",
				title: NSLocalizedString("Re-translate", comment: "Retranslate menu item"),
				isSelected: false
			) { [weak controller] in
				controller?.retranslate()
			})
		}

		items.append(RillinkDropdownItem(
			id: "tx_settings",
			title: NSLocalizedString("Translation Settings…", comment: "Translation settings menu item"),
			isSelected: false
		) {
			(NSApp.delegate as? AppDelegate)?.showPreferencesWindow(selectingTab: "Translation")
		})

		RillinkDropdownPresenter.shared.toggle(
			items: items,
			relativeTo: anchor,
			alignTrailing: true,
			minWidth: 196
		)
	}

	func installTranslationToastView() {
		translationToastView.translatesAutoresizingMaskIntoConstraints = false
		translationToastView.isHidden = true
		translationToastView.alphaValue = 0.0

		translationToastLabel.translatesAutoresizingMaskIntoConstraints = false
		translationToastLabel.font = NSFont.systemFont(ofSize: 12.0, weight: .medium)
		translationToastLabel.textColor = DesignTokens.Colors.textPrimary
		translationToastLabel.maximumNumberOfLines = 2
		translationToastLabel.lineBreakMode = .byTruncatingTail
		translationToastView.contentContainer.addSubview(translationToastLabel)

		let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(dismissTranslationToast))
		translationToastView.addGestureRecognizer(clickGesture)

		containerView.addSubview(translationToastView)
		NSLayoutConstraint.activate([
			translationToastView.topAnchor.constraint(equalTo: headerBarView.bottomAnchor, constant: 8),
			translationToastView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
			translationToastView.widthAnchor.constraint(lessThanOrEqualToConstant: 420),

			translationToastLabel.topAnchor.constraint(equalTo: translationToastView.contentContainer.topAnchor, constant: 8),
			translationToastLabel.bottomAnchor.constraint(equalTo: translationToastView.contentContainer.bottomAnchor, constant: -8),
			translationToastLabel.leadingAnchor.constraint(equalTo: translationToastView.contentContainer.leadingAnchor, constant: 12),
			translationToastLabel.trailingAnchor.constraint(equalTo: translationToastView.contentContainer.trailingAnchor, constant: -12)
		])
	}

	func showTranslationToast(message: String, isError: Bool) {
		translationToastDismissWorkItem?.cancel()
		translationToastLabel.stringValue = message
		translationToastLabel.textColor = isError ? DesignTokens.Colors.gestureDelete : DesignTokens.Colors.textPrimary
		translationToastView.isHidden = false
		bringOverlaysToFront()

		if Motion.reduceMotion {
			translationToastView.alphaValue = 1.0
		} else {
			Motion.animate(duration: Motion.micro, timingFunction: Motion.easeOut) {
				self.translationToastView.animator().alphaValue = 1.0
			}
		}

		let dismissWork = DispatchWorkItem { [weak self] in
			self?.dismissTranslationToast()
		}
		translationToastDismissWorkItem = dismissWork
		DispatchQueue.main.asyncAfter(deadline: .now() + 3.8, execute: dismissWork)
	}

	@objc func dismissTranslationToast() {
		translationToastDismissWorkItem?.cancel()
		translationToastDismissWorkItem = nil
		guard !translationToastView.isHidden else {
			return
		}
		if Motion.reduceMotion {
			translationToastView.alphaValue = 0.0
			translationToastView.isHidden = true
		} else {
			Motion.animate(duration: Motion.micro, timingFunction: Motion.easeOut, animations: {
				self.translationToastView.animator().alphaValue = 0.0
			}, completion: { [weak self] in
				self?.translationToastView.isHidden = true
			})
		}
	}

	func updateMouseoverLinkOverlay() {
		guard isViewLoaded else {
			return
		}
		linkOverlayView.mouseoverLink = showsMouseoverLinkOverlay ? mouseoverLink : nil
	}

	func createWebViewController() -> DetailWebViewController {
		let controller = DetailWebViewController()
		controller.delegate = self
		controller.state = .noSelection
		return controller
	}

	func installExtractionProgressView() {
		extractionProgressView.translatesAutoresizingMaskIntoConstraints = false
		containerView.addSubview(extractionProgressView)
		NSLayoutConstraint.activate([
			extractionProgressView.topAnchor.constraint(equalTo: containerView.topAnchor),
			extractionProgressView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
			extractionProgressView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
			extractionProgressView.heightAnchor.constraint(equalToConstant: 2.0)
		])
	}

	func webViewController(for mode: TimelineSourceMode) -> DetailWebViewController {
		switch mode {
		case .regular:
			return regularWebViewController
		case .search:
			if searchWebViewController == nil {
				searchWebViewController = createWebViewController()
			}
			return searchWebViewController!
		}
	}
}

// MARK: - DetailExtractionProgressView

private final class DetailExtractionProgressView: NSView {

	private let trackLayer = CALayer()
	private let barLayer = CALayer()
	private var isAnimating = false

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
		alphaValue = 0.0
		isHidden = true
		layer?.masksToBounds = true

		effectiveAppearance.performAsCurrentDrawingAppearance {
			trackLayer.backgroundColor = DesignTokens.Colors.accentAction.withAlphaComponent(0.14).cgColor
			barLayer.backgroundColor = DesignTokens.Colors.accentAction.cgColor
		}
		barLayer.cornerRadius = 1.0
		layer?.addSublayer(trackLayer)
		layer?.addSublayer(barLayer)
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		trackLayer.frame = bounds
		let barWidth = max(bounds.width * 0.28, 72.0)
		barLayer.frame = CGRect(x: -barWidth, y: 0, width: barWidth, height: bounds.height)
		CATransaction.commit()
		if isAnimating {
			restartSweepAnimation()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		effectiveAppearance.performAsCurrentDrawingAppearance {
			trackLayer.backgroundColor = DesignTokens.Colors.accentAction.withAlphaComponent(0.14).cgColor
			barLayer.backgroundColor = DesignTokens.Colors.accentAction.cgColor
		}
	}

	func setAnimating(_ animating: Bool) {
		guard animating != isAnimating else {
			return
		}
		isAnimating = animating

		if animating {
			isHidden = false
			needsLayout = true
			restartSweepAnimation()
			Motion.animate(duration: Motion.micro) {
				self.animator().alphaValue = 1.0
			}
		} else {
			Motion.animate(duration: Motion.micro, animations: {
				self.animator().alphaValue = 0.0
			}, completion: { [weak self] in
				guard let self, !self.isAnimating else {
					return
				}
				self.barLayer.removeAllAnimations()
				self.isHidden = true
			})
		}
	}

	private func restartSweepAnimation() {
		barLayer.removeAllAnimations()
		guard !Motion.reduceMotion else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			barLayer.frame = bounds
			CATransaction.commit()
			return
		}
		let width = bounds.width
		guard width > 0 else {
			return
		}
		let barWidth = max(width * 0.28, 72.0)
		let animation = CABasicAnimation(keyPath: "position.x")
		animation.fromValue = -barWidth * 0.5
		animation.toValue = width + barWidth * 0.5
		animation.duration = 1.05
		animation.repeatCount = .infinity
		animation.timingFunction = Motion.easeInOut
		barLayer.add(animation, forKey: "nnw.extraction.sweep")
	}
}

private final class FindBarHoverButton: NSButton {

	private var trackingAreaRef: NSTrackingArea?
	private var isHovered = false {
		didSet {
			if isHovered != oldValue {
				effectiveAppearance.performAsCurrentDrawingAppearance {
					let bg = isHovered ? DesignTokens.Colors.surfaceHover.cgColor : NSColor.clear.cgColor
					Motion.animateHoverLayer(layer, backgroundColor: bg, animated: true)
				}
			}
		}
	}

	init(symbol: String, tooltip: String, target: AnyObject?, action: Selector) {
		super.init(frame: .zero)
		translatesAutoresizingMaskIntoConstraints = false
		isBordered = false
		wantsLayer = true
		layer?.cornerRadius = 5.0
		image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
		contentTintColor = DesignTokens.Colors.textSecondary
		toolTip = tooltip
		self.target = target
		self.action = action
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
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
}
