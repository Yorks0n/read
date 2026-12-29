//
//  MagicPlusOverlayView.swift
//  NetNewsWire
//
//  Rillink V1.0 Magic Plus floating action button, context-aware import menu,
//  and inline Quick Save URL card (Section 5.2), matching the web prototype card texture,
//  crisp 14pt corners, soft airy shadow, two-line action rows, and 120ms ease-out hover curve.
//

import AppKit
import Account

enum MagicPlusContext {
	case inbox
	case subscriptions
	case general
}

@MainActor final class MagicPlusOverlayView: NSView {

	var contextProvider: (() -> MagicPlusContext)?
	var onAddSubscription: (() -> Void)?
	var onNewFolder: (() -> Void)?
	var onOpenNewsletterSetup: (() -> Void)?
	var onDidSaveLink: ((URL) -> Void)?
	var onCardVisibilityChanged: (() -> Void)?

	private(set) var isMenuOpen = false
	private var isQuickSaveExpanded = false

	var isExpanded: Bool {
		isMenuOpen || isQuickSaveExpanded
	}

	private let fabButton = MagicPlusFABButton()
	private let menuCard = RillinkFloatingCardView(cornerRadius: 14.0)
	private let menuStack = NSStackView()
	private let quickSaveCard = RillinkFloatingCardView(cornerRadius: 14.0)
	private let urlTextField = NSTextField()
	private let quickSaveHintLabel = NSTextField(labelWithString: "")
	private let quickSaveSubmitButton = NSButton()
	private let toastCard = RillinkFloatingCardView(cornerRadius: 10.0)
	private let toastLabel = NSTextField(labelWithString: "")

	nonisolated(unsafe) private var outsideClickMonitor: Any?
	private var toastDismissWorkItem: DispatchWorkItem?
	private var visibilityGeneration: UInt = 0
	private weak var previousFirstResponder: NSResponder?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	deinit {
		if let monitor = outsideClickMonitor {
			NSEvent.removeMonitor(monitor)
		}
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			closeAll(animated: false)
		}
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		guard !isHiddenOrHasHiddenAncestor else {
			return nil
		}
		let localPoint = convert(point, from: superview)
		if isMenuOpen && menuCard.frame.contains(localPoint) {
			return menuCard.hitTest(localPoint) ?? self
		}
		if isQuickSaveExpanded && quickSaveCard.frame.contains(localPoint) {
			return quickSaveCard.hitTest(localPoint) ?? self
		}
		return fabButton.hitTest(localPoint)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyColors()
	}

	// Clicks that land on card chrome (padding, labels) bubble up here; consume them.
	override func mouseDown(with event: NSEvent) {}
	override func mouseUp(with event: NSEvent) {}
	override func rightMouseDown(with event: NSEvent) {}

	// MARK: - Public API

	func install(in container: NSView, anchoredTo timeline: NSView) {
		// The cards can extend beyond the timeline pane, especially with the sidebar collapsed.
		translatesAutoresizingMaskIntoConstraints = false
		container.addSubview(self, positioned: .above, relativeTo: nil)
		NSLayoutConstraint.activate([
			topAnchor.constraint(equalTo: container.topAnchor),
			bottomAnchor.constraint(equalTo: container.bottomAnchor),
			leadingAnchor.constraint(equalTo: container.leadingAnchor),
			trailingAnchor.constraint(equalTo: container.trailingAnchor),
			fabButton.trailingAnchor.constraint(equalTo: timeline.safeAreaLayoutGuide.trailingAnchor, constant: -20),
			fabButton.bottomAnchor.constraint(equalTo: timeline.bottomAnchor, constant: -20),
			toastCard.centerXAnchor.constraint(equalTo: timeline.safeAreaLayoutGuide.centerXAnchor),
			toastCard.bottomAnchor.constraint(equalTo: timeline.bottomAnchor, constant: -24)
		])
	}

	func toggleMenu() {
		if isMenuOpen || isQuickSaveExpanded {
			closeAll(animated: true)
		} else {
			openMenu(animated: true)
		}
	}

	func setOverlayVisible(_ visible: Bool, animated: Bool) {
		visibilityGeneration &+= 1
		let generation = visibilityGeneration

		if visible {
			let wasHidden = isHidden || alphaValue < 0.99
			isHidden = false
			if animated && !Motion.reduceMotion && wasHidden {
				superview?.layoutSubtreeIfNeeded()
				layoutSubtreeIfNeeded()
				alphaValue = 0.0
				animateFABReveal()
				Motion.animate(duration: Motion.fast, timingFunction: Motion.easeOut) {
					self.animator().alphaValue = 1.0
				}
			} else {
				fabButton.layer?.removeAnimation(forKey: "rillink.fab.reveal")
				alphaValue = 1.0
			}
		} else {
			closeAll(animated: false)
			guard !isHidden else {
				alphaValue = 0.0
				return
			}
			if animated && !Motion.reduceMotion {
				Motion.animate(duration: Motion.hover, timingFunction: Motion.easeOut, animations: {
					self.animator().alphaValue = 0.0
				}, completion: { [weak self] in
					guard let self, self.visibilityGeneration == generation else {
						return
					}
					self.isHidden = true
				})
			} else {
				alphaValue = 0.0
				isHidden = true
			}
		}
	}

	func closeAll(animated: Bool = true) {
		guard isMenuOpen || isQuickSaveExpanded else {
			return
		}
		isMenuOpen = false
		isQuickSaveExpanded = false
		removeOutsideClickMonitor()
		restorePreviousFirstResponderIfNeeded()
		rotateFAB(open: false, animated: animated)

		let hideViews = {
			self.menuCard.animator().alphaValue = 0.0
			self.quickSaveCard.animator().alphaValue = 0.0
		}
		let finish: @Sendable @MainActor () -> Void = { [weak self] in
			guard let self, !self.isMenuOpen, !self.isQuickSaveExpanded else {
				return
			}
			self.menuCard.isHidden = true
			self.quickSaveCard.isHidden = true
		}

		if animated && !Motion.reduceMotion {
			Motion.animate(duration: Motion.hover, timingFunction: Motion.easeOut, animations: hideViews, completion: finish)
		} else {
			menuCard.alphaValue = 0.0
			quickSaveCard.alphaValue = 0.0
			menuCard.isHidden = true
			quickSaveCard.isHidden = true
		}
		onCardVisibilityChanged?()
	}

	func openQuickSaveCard() {
		capturePreviousFirstResponderIfNeeded()
		isMenuOpen = false
		isQuickSaveExpanded = true
		menuCard.isHidden = true
		menuCard.alphaValue = 0.0
		quickSaveHintLabel.stringValue = NSLocalizedString("Press Return to extract & save offline", comment: "Quick Save hint")

		// Auto-fill URL from clipboard if enabled and valid HTTP(S) URL.
		if ReadLaterManager.shared.autoFillClipboardURL,
		   let clipString = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
		   let url = URL(string: clipString),
		   let scheme = url.scheme?.lowercased(),
		   scheme == "http" || scheme == "https" {
			urlTextField.stringValue = clipString
		} else {
			urlTextField.stringValue = ""
		}

		quickSaveCard.isHidden = false
		layoutSubtreeIfNeeded()
		animateCardSpringReveal(quickSaveCard)
		Motion.animate(duration: Motion.fast, timingFunction: Motion.easeOut) {
			self.quickSaveCard.animator().alphaValue = 1.0
		}
		window?.makeFirstResponder(urlTextField)
		onCardVisibilityChanged?()
	}

	func showToast(_ message: String) {
		toastDismissWorkItem?.cancel()
		toastLabel.stringValue = message
		toastCard.isHidden = false
		Motion.animate(duration: Motion.fast, timingFunction: Motion.easeOut) {
			self.toastCard.animator().alphaValue = 1.0
		}
		let work = DispatchWorkItem { [weak self] in
			guard let self else {
				return
			}
			Motion.animate(duration: Motion.fast, timingFunction: Motion.easeOut, animations: {
				self.toastCard.animator().alphaValue = 0.0
			}, completion: { [weak self] in
				self?.toastCard.isHidden = true
			})
		}
		toastDismissWorkItem = work
		DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
	}
}

// MARK: - Private Setup & Interactions

private extension MagicPlusOverlayView {

	func commonInit() {
		wantsLayer = true
		layer?.masksToBounds = false

		// Floating Action Button (+) — perfect circle with hover shadow & centered rotating glyph
		fabButton.translatesAutoresizingMaskIntoConstraints = false
		fabButton.toolTip = NSLocalizedString("Quick Import (⌘N)", comment: "Magic Plus tooltip")
		fabButton.target = self
		fabButton.action = #selector(fabClicked(_:))
		addSubview(fabButton)

		// Popover Menu Card
		menuCard.translatesAutoresizingMaskIntoConstraints = false
		menuCard.isHidden = true
		menuCard.alphaValue = 0.0
		addSubview(menuCard)

		menuStack.translatesAutoresizingMaskIntoConstraints = false
		menuStack.orientation = .vertical
		menuStack.alignment = .leading
		menuStack.spacing = 2
		menuStack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
		menuCard.contentContainer.addSubview(menuStack)

		// Inline Quick Save Link Card
		quickSaveCard.translatesAutoresizingMaskIntoConstraints = false
		quickSaveCard.isHidden = true
		quickSaveCard.alphaValue = 0.0
		addSubview(quickSaveCard)

		let quickSaveTitle = NSTextField(labelWithString: NSLocalizedString("Save a Link to Inbox", comment: "Quick Save title"))
		quickSaveTitle.translatesAutoresizingMaskIntoConstraints = false
		quickSaveTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
		quickSaveTitle.textColor = DesignTokens.Colors.textPrimary
		quickSaveCard.contentContainer.addSubview(quickSaveTitle)

		urlTextField.translatesAutoresizingMaskIntoConstraints = false
		urlTextField.placeholderString = "https://example.com/article"
		urlTextField.font = NSFont.systemFont(ofSize: 13)
		urlTextField.bezelStyle = .roundedBezel
		urlTextField.usesSingleLineMode = true
		urlTextField.maximumNumberOfLines = 1
		urlTextField.lineBreakMode = .byTruncatingTail
		urlTextField.cell?.wraps = false
		urlTextField.cell?.isScrollable = true
		urlTextField.target = self
		urlTextField.action = #selector(submitQuickSave(_:))
		quickSaveCard.contentContainer.addSubview(urlTextField)

		quickSaveHintLabel.translatesAutoresizingMaskIntoConstraints = false
		quickSaveHintLabel.font = NSFont.systemFont(ofSize: 11)
		quickSaveHintLabel.textColor = DesignTokens.Colors.textMetadata
		quickSaveHintLabel.stringValue = NSLocalizedString("Press Return to extract & save offline", comment: "Quick Save hint")
		quickSaveCard.contentContainer.addSubview(quickSaveHintLabel)

		quickSaveSubmitButton.translatesAutoresizingMaskIntoConstraints = false
		quickSaveSubmitButton.title = NSLocalizedString("Save", comment: "Quick Save button")
		quickSaveSubmitButton.bezelStyle = .rounded
		quickSaveSubmitButton.keyEquivalent = "\r"
		quickSaveSubmitButton.target = self
		quickSaveSubmitButton.action = #selector(submitQuickSave(_:))
		quickSaveCard.contentContainer.addSubview(quickSaveSubmitButton)

		// Subtle Toast
		toastCard.translatesAutoresizingMaskIntoConstraints = false
		toastCard.isHidden = true
		toastCard.alphaValue = 0.0
		addSubview(toastCard)

		toastLabel.translatesAutoresizingMaskIntoConstraints = false
		toastLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
		toastLabel.textColor = DesignTokens.Colors.textPrimary
		toastCard.contentContainer.addSubview(toastLabel)

		for card in [menuCard, quickSaveCard] {
			let trailing = card.trailingAnchor.constraint(equalTo: fabButton.trailingAnchor)
			let bottom = card.bottomAnchor.constraint(equalTo: fabButton.topAnchor, constant: -14)
			trailing.priority = .defaultHigh
			bottom.priority = .defaultHigh
			NSLayoutConstraint.activate([
				trailing,
				bottom,
				card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
				card.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8)
			])
		}

		NSLayoutConstraint.activate([
			fabButton.widthAnchor.constraint(equalToConstant: 44),
			fabButton.heightAnchor.constraint(equalToConstant: 44),

			menuCard.widthAnchor.constraint(equalToConstant: 262),

			menuStack.topAnchor.constraint(equalTo: menuCard.contentContainer.topAnchor),
			menuStack.leadingAnchor.constraint(equalTo: menuCard.contentContainer.leadingAnchor),
			menuStack.trailingAnchor.constraint(equalTo: menuCard.contentContainer.trailingAnchor),
			menuStack.bottomAnchor.constraint(equalTo: menuCard.contentContainer.bottomAnchor),

			quickSaveCard.widthAnchor.constraint(equalToConstant: 320),

			quickSaveTitle.topAnchor.constraint(equalTo: quickSaveCard.contentContainer.topAnchor, constant: 14),
			quickSaveTitle.leadingAnchor.constraint(equalTo: quickSaveCard.contentContainer.leadingAnchor, constant: 14),
			quickSaveTitle.trailingAnchor.constraint(equalTo: quickSaveCard.contentContainer.trailingAnchor, constant: -14),

			urlTextField.topAnchor.constraint(equalTo: quickSaveTitle.bottomAnchor, constant: 8),
			urlTextField.leadingAnchor.constraint(equalTo: quickSaveCard.contentContainer.leadingAnchor, constant: 14),
			urlTextField.trailingAnchor.constraint(equalTo: quickSaveCard.contentContainer.trailingAnchor, constant: -14),

			quickSaveHintLabel.topAnchor.constraint(equalTo: urlTextField.bottomAnchor, constant: 8),
			quickSaveHintLabel.leadingAnchor.constraint(equalTo: quickSaveCard.contentContainer.leadingAnchor, constant: 14),
			quickSaveHintLabel.centerYAnchor.constraint(equalTo: quickSaveSubmitButton.centerYAnchor),

			quickSaveSubmitButton.topAnchor.constraint(equalTo: urlTextField.bottomAnchor, constant: 8),
			quickSaveSubmitButton.trailingAnchor.constraint(equalTo: quickSaveCard.contentContainer.trailingAnchor, constant: -14),
			quickSaveSubmitButton.bottomAnchor.constraint(equalTo: quickSaveCard.contentContainer.bottomAnchor, constant: -14),

			toastLabel.topAnchor.constraint(equalTo: toastCard.contentContainer.topAnchor, constant: 8),
			toastLabel.bottomAnchor.constraint(equalTo: toastCard.contentContainer.bottomAnchor, constant: -8),
			toastLabel.leadingAnchor.constraint(equalTo: toastCard.contentContainer.leadingAnchor, constant: 14),
			toastLabel.trailingAnchor.constraint(equalTo: toastCard.contentContainer.trailingAnchor, constant: -14)
		])

		NotificationCenter.default.addObserver(self, selector: #selector(newsletterConfigurationDidSync(_:)), name: .newsletterConfigurationDidSync, object: nil)
		applyColors()
	}

	func applyColors() {
		fabButton.refreshAppearance()
		menuCard.refreshAppearance()
		quickSaveCard.refreshAppearance()
		toastCard.refreshAppearance()
		toastLabel.textColor = DesignTokens.Colors.textPrimary
	}

	func rebuildMenuItems(for _: MagicPlusContext) {
		for view in menuStack.arrangedSubviews {
			menuStack.removeArrangedSubview(view)
			view.removeFromSuperview()
		}

		struct ItemSpec {
			let title: String
			let subtitle: String
			let symbol: String
			let tint: NSColor
			let onSelect: () -> Void
		}

		let saveLink = ItemSpec(
			title: NSLocalizedString("Save a Link", comment: "Magic Plus Save a Link"),
			subtitle: NSLocalizedString("Extract article & save to Inbox", comment: "Save a Link subtitle"),
			symbol: "link",
			tint: DesignTokens.Colors.semanticInbox,
			onSelect: { [weak self] in self?.openQuickSaveCard() }
		)
		let addSub = ItemSpec(
			title: NSLocalizedString("Add Subscription", comment: "Magic Plus Add Subscription"),
			subtitle: NSLocalizedString("Add RSS / Atom feed", comment: "Add Subscription subtitle"),
			symbol: "dot.radiowaves.up.forward",
			tint: DesignTokens.Colors.semanticUnread,
			onSelect: { [weak self] in
				self?.closeAll(animated: true)
				self?.onAddSubscription?()
			}
		)
		let newFolder = ItemSpec(
			title: NSLocalizedString("New Folder", comment: "Magic Plus New Folder"),
			subtitle: NSLocalizedString("Create RSS subscription folder", comment: "New Folder subtitle"),
			symbol: "folder",
			tint: DesignTokens.Colors.semanticAll,
			onSelect: { [weak self] in
				self?.closeAll(animated: true)
				self?.onNewFolder?()
			}
		)
		let newsletter = ItemSpec(
			title: NSLocalizedString("Newsletter Setup", comment: "Magic Plus Newsletter Setup"),
			subtitle: NSLocalizedString("Configure IMAP inbox", comment: "Newsletter Setup subtitle"),
			symbol: "envelope",
			tint: DesignTokens.Colors.semanticNewsletter,
			onSelect: { [weak self] in
				self?.closeAll(animated: true)
				self?.onOpenNewsletterSetup?()
			}
		)

		var ordered: [ItemSpec] = [saveLink, addSub, newFolder]
		if !NewsletterSyncManager.shared.hasConfiguredMailbox {
			ordered.append(newsletter)
		}

		for spec in ordered {
			let row = MagicPlusMenuRowView(
				title: spec.title,
				subtitle: spec.subtitle,
				symbol: spec.symbol,
				tint: spec.tint
			) { [weak self] in
				if self?.isMenuOpen == true {
					spec.onSelect()
				}
			}
			row.translatesAutoresizingMaskIntoConstraints = false
			menuStack.addArrangedSubview(row)
			NSLayoutConstraint.activate([
				row.widthAnchor.constraint(equalToConstant: 246),
				row.heightAnchor.constraint(equalToConstant: 48)
			])
		}
	}

	@objc func newsletterConfigurationDidSync(_ notification: Notification) {
		if isMenuOpen {
			rebuildMenuItems(for: contextProvider?() ?? .general)
		}
	}

	func openMenu(animated: Bool) {
		capturePreviousFirstResponderIfNeeded()
		let ctx = contextProvider?() ?? .general
		rebuildMenuItems(for: ctx)

		isMenuOpen = true
		isQuickSaveExpanded = false
		quickSaveCard.isHidden = true
		quickSaveCard.alphaValue = 0.0
		menuCard.isHidden = false
		layoutSubtreeIfNeeded()
		rotateFAB(open: true, animated: animated)
		installOutsideClickMonitor()

		if animated && !Motion.reduceMotion {
			menuCard.alphaValue = 0.0
			animateCardSpringReveal(menuCard)
			Motion.animate(duration: Motion.magicPlus, timingFunction: Motion.easeOut) {
				self.menuCard.animator().alphaValue = 1.0
			}
		} else {
			menuCard.alphaValue = 1.0
		}
		onCardVisibilityChanged?()
	}

	func capturePreviousFirstResponderIfNeeded() {
		guard previousFirstResponder == nil,
			  let window,
			  let responder = window.firstResponder else {
			return
		}
		if let view = responder as? NSView, view.isDescendant(of: self) {
			return
		}
		previousFirstResponder = responder
	}

	func restorePreviousFirstResponderIfNeeded() {
		let savedResponder = previousFirstResponder
		previousFirstResponder = nil

		guard let window,
			  let currentResponder = window.firstResponder as? NSView,
			  currentResponder.isDescendant(of: self) else {
			return
		}

		if let savedView = savedResponder as? NSView,
		   savedView.window === window,
		   !savedView.isHiddenOrHasHiddenAncestor {
			window.makeFirstResponder(savedView)
		} else {
			window.makeFirstResponder(nil)
		}
	}

	func animateCardSpringReveal(_ card: NSView) {
		guard !Motion.reduceMotion, let layer = card.layer else {
			return
		}
		let midX = card.bounds.midX
		let midY = card.bounds.midY
		var startTransform = CATransform3DMakeTranslation(midX, midY - 8.0, 0)
		startTransform = CATransform3DScale(startTransform, 0.94, 0.94, 1.0)
		startTransform = CATransform3DTranslate(startTransform, -midX, -midY, 0)

		let anim = CASpringAnimation(keyPath: "transform")
		anim.fromValue = startTransform
		anim.toValue = CATransform3DIdentity
		anim.duration = Motion.magicPlus
		anim.damping = 15.0
		anim.stiffness = 240.0
		anim.isRemovedOnCompletion = true
		layer.add(anim, forKey: "rillink.card.spring")
	}

	func rotateFAB(open: Bool, animated: Bool) {
		fabButton.setOpen(open, animated: animated)
	}

	func animateFABReveal() {
		guard !Motion.reduceMotion, let layer = fabButton.layer else {
			return
		}
		let midX = fabButton.bounds.midX
		let midY = fabButton.bounds.midY
		var startTransform = CATransform3DMakeTranslation(midX, midY, 0)
		startTransform = CATransform3DScale(startTransform, 0.86, 0.86, 1.0)
		startTransform = CATransform3DTranslate(startTransform, -midX, -midY, 0)

		let anim = CABasicAnimation(keyPath: "transform")
		anim.fromValue = startTransform
		anim.toValue = CATransform3DIdentity
		anim.duration = Motion.fast
		anim.timingFunction = Motion.easeOut
		anim.isRemovedOnCompletion = true
		layer.add(anim, forKey: "rillink.fab.reveal")
	}

	func installOutsideClickMonitor() {
		removeOutsideClickMonitor()
		outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
			guard let self, let superview = self.superview else {
				return event
			}
			if event.window === self.window,
			   self.hitTest(superview.convert(event.locationInWindow, from: nil)) == nil {
				self.closeAll(animated: true)
			}
			return event
		}
	}

	func removeOutsideClickMonitor() {
		if let monitor = outsideClickMonitor {
			NSEvent.removeMonitor(monitor)
			outsideClickMonitor = nil
		}
	}

	// MARK: - Actions

	@objc func fabClicked(_ sender: Any?) {
		toggleMenu()
	}

	@objc func submitQuickSave(_ sender: Any?) {
		guard isQuickSaveExpanded else {
			return
		}
		let raw = urlTextField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !raw.isEmpty else {
			return
		}
		let normalized = raw.contains("://") ? raw : "https://\(raw)"
		guard let url = URL(string: normalized),
			  let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https" else {
			quickSaveHintLabel.stringValue = NSLocalizedString("Please enter a valid http/https URL", comment: "Invalid URL")
			return
		}

		closeAll(animated: true)
		showToast(NSLocalizedString("Saving link to Inbox…", comment: "Saving toast"))

		Task { @MainActor [weak self] in
			do {
				_ = try await ReadLaterManager.shared.saveLink(url: url)
				self?.showToast(NSLocalizedString("Saved to Inbox", comment: "Saved toast"))
				self?.onDidSaveLink?(url)
			} catch {
				self?.showToast(String(format: NSLocalizedString("Failed to save: %@", comment: "Save failed toast"), error.localizedDescription))
			}
		}
	}
}

// MARK: - Perfect Circular Magic Plus FAB with Hover Elevation & Centered Glyph Rotation

private final class MagicPlusFABButton: RillinkInteractiveButton {

	private let circleLayer = CALayer()
	private let plusImageView = NSImageView()
	private var isOpen = false

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	private func commonInit() {
		isBordered = false
		title = ""
		image = nil
		focusRingShape = .circle
		layer?.masksToBounds = false
		setAccessibilityRole(.button)
		setAccessibilityLabel(NSLocalizedString("Quick Import", comment: "Magic Plus"))

		circleLayer.cornerRadius = 22.0
		circleLayer.masksToBounds = false
		layer?.addSublayer(circleLayer)

		plusImageView.translatesAutoresizingMaskIntoConstraints = false
		plusImageView.wantsLayer = true
		plusImageView.imageScaling = .scaleProportionallyDown
		plusImageView.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
		plusImageView.contentTintColor = .white
		plusImageView.setAccessibilityElement(false)
		addSubview(plusImageView)

		NSLayoutConstraint.activate([
			plusImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
			plusImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
			plusImageView.widthAnchor.constraint(equalToConstant: 20),
			plusImageView.heightAnchor.constraint(equalToConstant: 20)
		])

		refreshAppearance()
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		circleLayer.frame = bounds
		circleLayer.cornerRadius = min(bounds.width, bounds.height) / 2.0
		circleLayer.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
		CATransaction.commit()
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		let localPoint = convert(point, from: superview)
		return bounds.contains(localPoint) ? self : nil
	}

	override func visualStateDidChange(animated: Bool) {
		refreshAppearance(animatedElevation: animated)
	}

	func refreshAppearance(animatedElevation: Bool = false) {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let baseColor = DesignTokens.Colors.accentAction
			let fillColor: NSColor
			if isPressed {
				fillColor = baseColor.blended(withFraction: 0.16, of: .black) ?? baseColor
			} else {
				fillColor = baseColor
			}
			circleLayer.backgroundColor = fillColor.cgColor
			let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
			circleLayer.shadowColor = isDark
				? NSColor.black.cgColor
				: DesignTokens.Colors.accentAction.cgColor
		}
		updateHoverElevation(animated: animatedElevation)
	}

	func setOpen(_ open: Bool, animated: Bool) {
		isOpen = open
		guard let iconLayer = plusImageView.layer else {
			return
		}
		let midX = plusImageView.bounds.midX
		let midY = plusImageView.bounds.midY
		let angle: CGFloat = open ? (.pi / 4.0) : 0.0
		var target = CATransform3DMakeTranslation(midX, midY, 0)
		target = CATransform3DRotate(target, angle, 0, 0, 1)
		target = CATransform3DTranslate(target, -midX, -midY, 0)

		if animated && !Motion.reduceMotion {
			let anim = CASpringAnimation(keyPath: "transform")
			anim.fromValue = iconLayer.presentation()?.transform ?? iconLayer.transform
			anim.toValue = target
			anim.duration = Motion.magicPlus
			anim.damping = 14.0
			anim.stiffness = 220.0
			anim.isRemovedOnCompletion = true
			iconLayer.transform = target
			iconLayer.add(anim, forKey: "rillink.fab.icon.rotate")
		} else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			iconLayer.transform = target
			CATransaction.commit()
		}
	}

	private func updateHoverElevation(animated: Bool) {
		let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		let targetOpacity: Float
		let targetRadius: CGFloat
		let targetOffset: CGSize
		let scale: CGFloat

		if isPressed {
			targetOpacity = isDark ? 0.30 : 0.22
			targetRadius = 6.0
			targetOffset = CGSize(width: 0, height: -2.0)
			scale = 0.95
		} else if isHovered {
			targetOpacity = isDark ? 0.62 : 0.50
			targetRadius = 16.0
			targetOffset = CGSize(width: 0, height: -6.0)
			scale = 1.05
		} else {
			targetOpacity = isDark ? 0.36 : 0.28
			targetRadius = 9.0
			targetOffset = CGSize(width: 0, height: -3.0)
			scale = 1.0
		}

		let midX = bounds.midX
		let midY = bounds.midY
		var targetTransform = CATransform3DMakeTranslation(midX, midY, 0)
		targetTransform = CATransform3DScale(targetTransform, scale, scale, 1.0)
		targetTransform = CATransform3DTranslate(targetTransform, -midX, -midY, 0)

		Motion.animateHoverLayer(
			circleLayer,
			shadowOpacity: targetOpacity,
			shadowRadius: targetRadius,
			shadowOffset: targetOffset,
			animated: animated
		)

		let dur = (animated && !Motion.reduceMotion) ? Motion.hover : 0.0
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if dur > 0 {
			let anim = CABasicAnimation(keyPath: "transform")
			anim.fromValue = circleLayer.presentation()?.transform ?? circleLayer.transform
			anim.toValue = targetTransform
			anim.duration = dur
			anim.timingFunction = Motion.easeOut
			circleLayer.add(anim, forKey: "rillink.fab.scale")
		}
		circleLayer.transform = targetTransform
		CATransaction.commit()
	}
}

// MARK: - Two-Line Magic Plus Menu Row (Matches Web Prototype `.magic-menu-item`)

private final class MagicPlusMenuRowView: RillinkInteractiveButton {

	private let onSelect: () -> Void
	private let iconView = NSImageView()
	private let titleLabel = NSTextField(labelWithString: "")
	private let subtitleLabel = NSTextField(labelWithString: "")

	init(title: String, subtitle: String, symbol: String, tint: NSColor, onSelect: @escaping () -> Void) {
		self.onSelect = onSelect
		super.init(frame: .zero)

		self.title = ""
		self.image = nil
		focusRingShape = .roundedRect(8.0)
		layer?.cornerRadius = 8.0
		target = self
		action = #selector(rowActivated(_:))
		setAccessibilityRole(.button)
		setAccessibilityLabel("\(title), \(subtitle)")

		iconView.translatesAutoresizingMaskIntoConstraints = false
		iconView.imageScaling = .scaleProportionallyDown
		iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15.0, weight: .regular))
		iconView.contentTintColor = tint
		iconView.setAccessibilityElement(false)
		addSubview(iconView)

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.stringValue = title
		titleLabel.font = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.isSelectable = false
		titleLabel.setAccessibilityElement(false)
		addSubview(titleLabel)

		subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
		subtitleLabel.stringValue = subtitle
		subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
		subtitleLabel.textColor = DesignTokens.Colors.textMetadata
		subtitleLabel.lineBreakMode = .byTruncatingTail
		subtitleLabel.isSelectable = false
		subtitleLabel.setAccessibilityElement(false)
		addSubview(subtitleLabel)

		NSLayoutConstraint.activate([
			iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
			iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
			iconView.widthAnchor.constraint(equalToConstant: 20),
			iconView.heightAnchor.constraint(equalToConstant: 20),

			titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
			titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
			titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),

			subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
			subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
			subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1.5)
		])

		visualStateDidChange(animated: false)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		bounds.contains(convert(point, from: superview)) ? self : nil
	}

	@objc private func rowActivated(_ sender: Any?) {
		guard window != nil, !isHiddenOrHasHiddenAncestor else {
			return
		}
		onSelect()
	}

	override func accessibilityPerformPress() -> Bool {
		rowActivated(nil)
		return true
	}

	override func visualStateDidChange(animated: Bool) {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bg: CGColor
			if isPressed {
				bg = DesignTokens.Colors.surfaceSelection.cgColor
			} else if isHovered {
				bg = DesignTokens.Colors.surfaceHover.cgColor
			} else {
				bg = NSColor.clear.cgColor
			}
			Motion.animateHoverLayer(layer, backgroundColor: bg, animated: animated)
		}
	}
}
