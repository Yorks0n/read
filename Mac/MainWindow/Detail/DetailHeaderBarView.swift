//
//  DetailHeaderBarView.swift
//  NetNewsWire
//
//  Rillink V1.0 minimal 44pt reader top bar (Sections 4.2 & 4.3, `.reader-topbar`):
//  Left:  `< CollectionTitle` (Back to Management) + `⛶ Focus` (Focus Mode toggle)
//  Right: Read/Unread circle dot, `Archive`/`Archived`, In-Reader Find (`🔍`), `Aa` Typography, Trash (`🗑`)
//

import AppKit
import Articles

final class DetailHeaderBarView: NSView {

	var onBackToManagement: (() -> Void)?
	var onToggleFocusMode: (() -> Void)?
	var onToggleRead: (() -> Void)?
	var onToggleDefaultTranslation: (() -> Void)?
	var onOpenTranslationMenu: ((NSView) -> Void)?
	var onToggleArchive: (() -> Void)?
	var onFindInArticle: (() -> Void)?
	var onOpenTypographyPopover: ((NSView) -> Void)?
	var onOpenInBrowser: (() -> Void)?
	var onMoveToTrash: (() -> Void)?

	private let backButton = DetailQuietBarButton()
	private let focusButton = DetailQuietBarButton()

	private let readDotButton = DetailQuietBarButton()
	private let translateButton = DetailTranslateBarButton()
	private let archiveButton = DetailQuietBarButton()
	private let findButton = DetailQuietBarButton()
	private let typographyButton = DetailQuietBarButton()
	private let trashButton = DetailQuietBarButton()

	private var leftStackLeadingConstraint: NSLayoutConstraint?

	private var collectionTitle = NSLocalizedString("All Articles", comment: "Default back label")
	private var isFocusMode = false
	private var isRead = true
	private var isArchived = false
	private var translationMode: ArticleTranslationMode = .original
	private var translationProgress: TranslationProgressState = .idle
	private var isScrolled = false
	private var isHovered = false
	private var trackingAreaRef: NSTrackingArea?

	override var mouseDownCanMoveWindow: Bool {
		true
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	override var wantsUpdateLayer: Bool {
		true
	}

	override func updateLayer() {
		applyColors()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyColors()
		needsDisplay = true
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

	override func mouseEntered(with event: NSEvent) {
		super.mouseEntered(with: event)
		isHovered = true
		updateRestOpacity(animated: true)
	}

	override func mouseExited(with event: NSEvent) {
		super.mouseExited(with: event)
		isHovered = false
		updateRestOpacity(animated: true)
	}

	// MARK: - Public Updates (In-Place, Zero Reload)

	func setCollectionTitle(_ title: String) {
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		collectionTitle = trimmed.isEmpty ? NSLocalizedString("Back", comment: "Back fallback") : trimmed
		updateBackButtonTitle()
	}

	func update(for article: Article?) {
		guard let article else {
			readDotButton.isHidden = true
			translateButton.isHidden = true
			archiveButton.isHidden = true
			findButton.isHidden = true
			trashButton.isHidden = true
			return
		}
		readDotButton.isHidden = article.isTrashedArticle
		translateButton.isHidden = false
		archiveButton.isHidden = article.isTrashedArticle
		findButton.isHidden = false
		trashButton.isHidden = !article.canMoveToTrash

		updateStatusIcons(isRead: article.status.read, isArchived: article.status.starred)
		updateTranslationAppearance()
	}

	func updateTranslationState(mode: ArticleTranslationMode, progress: TranslationProgressState) {
		self.translationMode = mode
		self.translationProgress = progress
		updateTranslationAppearance()
	}

	func updateStatusIcons(isRead: Bool, isArchived: Bool) {
		self.isRead = isRead
		self.isArchived = isArchived

		let readCfg = NSImage.SymbolConfiguration(pointSize: isRead ? 12.5 : 10.5, weight: .medium)
		let readSymbol = isRead ? "circle" : "circle.fill"
		readDotButton.image = NSImage(systemSymbolName: readSymbol, accessibilityDescription: isRead ? "Mark Unread" : "Mark Read")?.withSymbolConfiguration(readCfg)
		readDotButton.toolTip = isRead ? NSLocalizedString("Mark as Unread (M)", comment: "Mark unread") : NSLocalizedString("Mark as Read (M)", comment: "Mark read")
		readDotButton.contentTintColor = isRead ? DesignTokens.Colors.textMetadata : DesignTokens.Colors.accentAction

		let archiveCfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
		let archiveSymbol = isArchived ? "archivebox.fill" : "archivebox"
		let archiveTitle = isArchived
			? NSLocalizedString("Archived", comment: "Archived label")
			: NSLocalizedString("Archive", comment: "Archive label")
		let archiveColor = isArchived ? DesignTokens.Colors.semanticArchive : DesignTokens.Colors.textMetadata
		archiveButton.image = NSImage(systemSymbolName: archiveSymbol, accessibilityDescription: archiveTitle)?.withSymbolConfiguration(archiveCfg)
		archiveButton.toolTip = isArchived ? NSLocalizedString("Remove from Archive (E)", comment: "Unarchive") : NSLocalizedString("Archive (E)", comment: "Archive")
		archiveButton.contentTintColor = archiveColor
		archiveButton.configureTextTitle(archiveTitle, color: archiveColor, leadingSpace: " ", trailingSpace: " ")
	}

	func setFocusMode(_ focus: Bool) {
		isFocusMode = focus
		backButton.isHidden = focus
		// Shift left controls past macOS traffic lights when Focus mode collapses Sidebar & List.
		leftStackLeadingConstraint?.constant = focus ? 84.0 : 14.0
		updateFocusButtonAppearance()
		updateRestOpacity(animated: true)
	}

	func setScrolled(_ scrolled: Bool) {
		guard isScrolled != scrolled else {
			return
		}
		isScrolled = scrolled
		updateRestOpacity(animated: true)
	}
}

private extension DetailHeaderBarView {

	func commonInit() {
		wantsLayer = true

		// Left: `< CollectionTitle` + `⛶ Focus`
		configureLabelledButton(
			backButton,
			symbol: "chevron.left",
			pointSize: 11.5,
			weight: .semibold,
			tooltip: NSLocalizedString("Back to List (Esc)", comment: "Back to Management"),
			action: #selector(backClicked(_:))
		)
		configureLabelledButton(
			focusButton,
			symbol: "viewfinder",
			pointSize: 12.5,
			weight: .regular,
			tooltip: NSLocalizedString("Focus Mode (⌘⇧F)", comment: "Focus Mode"),
			action: #selector(focusClicked(_:))
		)

		// Right: Read/Unread dot + Translate + `Archive`/`Archived` + `🔍` Find + `Aa` + `🗑` Trash
		configureIconButton(
			readDotButton,
			symbol: "circle",
			pointSize: 12.5,
			tooltip: NSLocalizedString("Toggle Read (M)", comment: "Toggle Read"),
			action: #selector(readClicked(_:))
		)
		translateButton.translatesAutoresizingMaskIntoConstraints = false
		translateButton.isBordered = false
		translateButton.wantsLayer = true
		translateButton.layer?.cornerRadius = 6.0
		translateButton.onShortClick = { [weak self] in
			self?.onToggleDefaultTranslation?()
		}
		translateButton.onLongPressOrRightClick = { [weak self] anchor in
			self?.onOpenTranslationMenu?(anchor)
		}
		configureLabelledButton(
			archiveButton,
			symbol: "archivebox",
			pointSize: 12.5,
			weight: .regular,
			tooltip: NSLocalizedString("Archive (E)", comment: "Archive"),
			action: #selector(archiveClicked(_:))
		)
		configureIconButton(
			findButton,
			symbol: "magnifyingglass",
			pointSize: 12.5,
			tooltip: NSLocalizedString("Find in Article (⌘F)", comment: "Find in article"),
			action: #selector(findClicked(_:))
		)

		typographyButton.translatesAutoresizingMaskIntoConstraints = false
		typographyButton.isBordered = false
		typographyButton.wantsLayer = true
		typographyButton.layer?.cornerRadius = 6.0
		typographyButton.toolTip = NSLocalizedString("Typography & Appearance", comment: "Aa button tooltip")
		typographyButton.target = self
		typographyButton.action = #selector(typographyClicked(_:))

		configureIconButton(
			trashButton,
			symbol: "trash",
			pointSize: 12.5,
			tooltip: NSLocalizedString("Move to Trash (⌫)", comment: "Move to Trash"),
			action: #selector(trashClicked(_:))
		)

		let leftStack = NSStackView(views: [backButton, focusButton])
		leftStack.translatesAutoresizingMaskIntoConstraints = false
		leftStack.orientation = .horizontal
		leftStack.alignment = .centerY
		leftStack.spacing = 4
		addSubview(leftStack)

		let rightStack = NSStackView(views: [readDotButton, translateButton, archiveButton, findButton, typographyButton, trashButton])
		rightStack.translatesAutoresizingMaskIntoConstraints = false
		rightStack.orientation = .horizontal
		rightStack.alignment = .centerY
		rightStack.spacing = 4
		addSubview(rightStack)

		let leadingConstraint = leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
		leftStackLeadingConstraint = leadingConstraint

		NSLayoutConstraint.activate([
			heightAnchor.constraint(equalToConstant: 40.0),

			leadingConstraint,
			leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),

			rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
			rightStack.centerYAnchor.constraint(equalTo: centerYAnchor),

			backButton.heightAnchor.constraint(equalToConstant: 26),
			focusButton.heightAnchor.constraint(equalToConstant: 26),
			readDotButton.widthAnchor.constraint(equalToConstant: 26),
			readDotButton.heightAnchor.constraint(equalToConstant: 26),
			translateButton.widthAnchor.constraint(equalToConstant: 26),
			translateButton.heightAnchor.constraint(equalToConstant: 26),
			archiveButton.heightAnchor.constraint(equalToConstant: 26),
			findButton.widthAnchor.constraint(equalToConstant: 26),
			findButton.heightAnchor.constraint(equalToConstant: 26),
			typographyButton.widthAnchor.constraint(equalToConstant: 30),
			typographyButton.heightAnchor.constraint(equalToConstant: 26),
			trashButton.widthAnchor.constraint(equalToConstant: 26),
			trashButton.heightAnchor.constraint(equalToConstant: 26)
		])

		applyColors()
	}

	func configureIconButton(_ button: DetailQuietBarButton, symbol: String, pointSize: CGFloat, tooltip: String, action: Selector) {
		button.translatesAutoresizingMaskIntoConstraints = false
		button.isBordered = false
		button.wantsLayer = true
		button.layer?.cornerRadius = 6.0
		button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular))
		button.toolTip = tooltip
		button.target = self
		button.action = action
	}

	func configureLabelledButton(_ button: DetailQuietBarButton, symbol: String, pointSize: CGFloat, weight: NSFont.Weight, tooltip: String, action: Selector) {
		button.translatesAutoresizingMaskIntoConstraints = false
		button.isBordered = false
		button.wantsLayer = true
		button.layer?.cornerRadius = 6.0
		button.imagePosition = .imageLeading
		button.imageHugsTitle = true
		button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
		button.toolTip = tooltip
		button.target = self
		button.action = action
	}

	func updateBackButtonTitle() {
		let color = DesignTokens.Colors.textMetadata
		backButton.contentTintColor = color
		backButton.configureTextTitle(collectionTitle, color: color, leadingSpace: " ", trailingSpace: " ")
	}

	func updateFocusButtonAppearance() {
		let title = isFocusMode
			? NSLocalizedString("Exit Focus", comment: "Exit Focus label")
			: NSLocalizedString("Focus", comment: "Focus label")
		let symbol = isFocusMode ? "arrow.down.right.and.arrow.up.left" : "viewfinder"
		let color = isFocusMode ? DesignTokens.Colors.accentAction : DesignTokens.Colors.textMetadata
		focusButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.0, weight: .regular))
		focusButton.toolTip = isFocusMode
			? NSLocalizedString("Exit Focus Mode (Esc)", comment: "Exit Focus Mode")
			: NSLocalizedString("Focus Mode (⌘⇧F)", comment: "Enter Focus Mode")
		focusButton.contentTintColor = color
		focusButton.configureTextTitle(title, color: color, leadingSpace: " ", trailingSpace: " ")
		focusButton.isActiveTint = isFocusMode
	}

	func updateTranslationAppearance() {
		let isActive = translationMode != .original || translationProgress.isInProgress
		let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: isActive ? .medium : .regular)
		let symbol = NSImage(systemSymbolName: "translate", accessibilityDescription: NSLocalizedString("Translate", comment: "Translate button"))?
			.withSymbolConfiguration(cfg)
		translateButton.image = symbol
		translateButton.contentTintColor = isActive ? DesignTokens.Colors.accentAction : DesignTokens.Colors.textMetadata
		translateButton.isActiveTint = isActive

		switch translationMode {
		case .original:
			let defaultLabel = TranslationSettingsStore.shared.config.defaultMode.displayName
			translateButton.toolTip = String(
				format: NSLocalizedString("Translate (%@) · Hold or Right-Click for Modes", comment: "Translate button tooltip idle"),
				defaultLabel
			)
		case .translated, .bilingual:
			translateButton.toolTip = String(
				format: NSLocalizedString("%@ · Click for Original · Hold or Right-Click for Modes", comment: "Translate button tooltip active"),
				translationMode.displayName
			)
		}
	}

	func applyColors() {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			layer?.backgroundColor = DesignTokens.Colors.surfaceCanvas.cgColor
		}
		findButton.contentTintColor = DesignTokens.Colors.textMetadata
		trashButton.contentTintColor = DesignTokens.Colors.textMetadata
		typographyButton.attributedTitle = NSAttributedString(
			string: "Aa",
			attributes: [
				.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
				.foregroundColor: DesignTokens.Colors.textMetadata
			]
		)
		updateBackButtonTitle()
		updateFocusButtonAppearance()
		updateStatusIcons(isRead: isRead, isArchived: isArchived)
		updateTranslationAppearance()
	}

	func updateRestOpacity(animated: Bool) {
		let targetAlpha: CGFloat
		if isHovered {
			targetAlpha = 1.0
		} else if isFocusMode {
			targetAlpha = isScrolled ? 0.16 : 0.55
		} else {
			targetAlpha = isScrolled ? 0.60 : 1.0
		}
		if animated && !Motion.reduceMotion {
			Motion.animate(duration: Motion.hover, timingFunction: Motion.easeOut) {
				self.animator().alphaValue = targetAlpha
			}
		} else {
			alphaValue = targetAlpha
		}
	}

	@objc func backClicked(_ sender: Any?) { onBackToManagement?() }
	@objc func focusClicked(_ sender: Any?) { onToggleFocusMode?() }
	@objc func readClicked(_ sender: Any?) { onToggleRead?() }
	@objc func archiveClicked(_ sender: Any?) { onToggleArchive?() }
	@objc func findClicked(_ sender: Any?) { onFindInArticle?() }
	@objc func typographyClicked(_ sender: NSButton) { onOpenTypographyPopover?(sender) }
	@objc func trashClicked(_ sender: Any?) { onMoveToTrash?() }
}

private class DetailQuietBarButton: RillinkInteractiveButton {

	var isActiveTint = false {
		didSet {
			visualStateDidChange(animated: true)
		}
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		focusRingShape = .roundedRect(6.0)
		layer?.cornerRadius = 6.0
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		focusRingShape = .roundedRect(6.0)
		layer?.cornerRadius = 6.0
	}

	override var intrinsicContentSize: NSSize {
		let base = super.intrinsicContentSize
		if !attributedTitle.string.isEmpty {
			return NSSize(width: base.width + 10.0, height: max(base.height, 26.0))
		}
		return base
	}

	func configureTextTitle(_ text: String, color: NSColor, leadingSpace: String = " ", trailingSpace: String = " ") {
		attributedTitle = NSAttributedString(
			string: "\(leadingSpace)\(text)\(trailingSpace)",
			attributes: [
				.font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
				.foregroundColor: color
			]
		)
		invalidateIntrinsicContentSize()
	}

	override func visualStateDidChange(animated: Bool) {
		let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bg: CGColor
			if isPressed && isEnabled {
				bg = isActiveTint
					? DesignTokens.Colors.accentAction.withAlphaComponent(isDark ? 0.28 : 0.20).cgColor
					: DesignTokens.Colors.surfaceSelection.cgColor
			} else if isActiveTint {
				bg = DesignTokens.Colors.accentActionSoft.cgColor
			} else if isHovered && isEnabled {
				bg = DesignTokens.Colors.surfaceHover.cgColor
			} else {
				bg = NSColor.clear.cgColor
			}
			Motion.animateHoverLayer(layer, backgroundColor: bg, animated: animated)
		}
	}
}

/// Reader Translate button supporting single-click default-mode toggle,
/// press-and-hold (0.35s) or right-click mode menu popup, and full keyboard activation.
private final class DetailTranslateBarButton: DetailQuietBarButton {

	var onShortClick: (() -> Void)?
	var onLongPressOrRightClick: ((NSView) -> Void)?

	private var longPressWorkItem: DispatchWorkItem?
	private var didTriggerLongPress = false

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		target = self
		action = #selector(handleKeyboardClick(_:))
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		target = self
		action = #selector(handleKeyboardClick(_:))
	}

	@objc private func handleKeyboardClick(_ sender: Any?) {
		onShortClick?()
	}

	override func keyDown(with event: NSEvent) {
		if event.keyCode == 125 { // Down arrow opens translation mode menu
			onLongPressOrRightClick?(self)
			return
		}
		super.keyDown(with: event)
	}

	override func accessibilityPerformPress() -> Bool {
		onShortClick?()
		return true
	}

	override func accessibilityPerformShowMenu() -> Bool {
		onLongPressOrRightClick?(self)
		return true
	}

	override func mouseDown(with event: NSEvent) {
		RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: window)
		if event.modifierFlags.contains(.control) {
			onLongPressOrRightClick?(self)
			return
		}
		didTriggerLongPress = false
		longPressWorkItem?.cancel()
		setPressedState(true)

		let workItem = DispatchWorkItem { [weak self] in
			guard let self else {
				return
			}
			self.didTriggerLongPress = true
			self.setPressedState(false)
			self.onLongPressOrRightClick?(self)
		}
		longPressWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: workItem)
	}

	override func mouseDragged(with event: NSEvent) {
		let location = convert(event.locationInWindow, from: nil)
		let inside = bounds.insetBy(dx: -8, dy: -8).contains(location)
		setPressedState(inside && !didTriggerLongPress)
		if !inside {
			longPressWorkItem?.cancel()
			longPressWorkItem = nil
		}
	}

	override func mouseUp(with event: NSEvent) {
		longPressWorkItem?.cancel()
		longPressWorkItem = nil
		setPressedState(false)
		guard !didTriggerLongPress else {
			didTriggerLongPress = false
			return
		}
		let location = convert(event.locationInWindow, from: nil)
		if bounds.contains(location) {
			onShortClick?()
		}
	}

	override func rightMouseDown(with event: NSEvent) {
		RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: window)
		longPressWorkItem?.cancel()
		longPressWorkItem = nil
		setPressedState(false)
		onLongPressOrRightClick?(self)
	}
}
