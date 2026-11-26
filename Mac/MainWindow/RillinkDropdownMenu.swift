//
//  RillinkDropdownMenu.swift
//  NetNewsWire
//
//  Unified Rillink V1.0 floating card surface (`RillinkFloatingCardView`) and dropdown popover
//  (`.rill-dd-menu`) with dual-layer soft shadows matching the web prototype `--popover-shadow`.
//

import AppKit

/// Reusable floating surface card with unclipped dual-layer Core Animation soft shadows
/// (ambient + contact) that AppKit never clears, matching `--popover-bg`, `--popover-border`,
/// and `--popover-shadow` across dropdowns, Magic Plus, and the in-reader find bar.
final class RillinkFloatingCardView: NSView {

	let contentContainer = NSView()

	private let ambientShadowLayer = CALayer()
	private let contactShadowLayer = CALayer()
	private let blurView = NSVisualEffectView()
	private let cornerRadius: CGFloat
	private let usesBackdropBlur: Bool

	init(cornerRadius: CGFloat = 10.0, usesBackdropBlur: Bool = false) {
		self.cornerRadius = cornerRadius
		self.usesBackdropBlur = usesBackdropBlur
		super.init(frame: .zero)
		commonInit()
	}

	required init?(coder: NSCoder) {
		self.cornerRadius = 10.0
		self.usesBackdropBlur = false
		super.init(coder: coder)
		commonInit()
	}

	private func commonInit() {
		wantsLayer = true
		layer?.masksToBounds = false

		for shadowLayer in [ambientShadowLayer, contactShadowLayer] {
			shadowLayer.cornerRadius = cornerRadius
			shadowLayer.masksToBounds = false
			layer?.addSublayer(shadowLayer)
		}

		if usesBackdropBlur {
			blurView.translatesAutoresizingMaskIntoConstraints = false
			blurView.material = .popover
			blurView.blendingMode = .behindWindow
			blurView.state = .active
			blurView.wantsLayer = true
			blurView.layer?.cornerRadius = cornerRadius
			blurView.layer?.masksToBounds = true
			addSubview(blurView)
			NSLayoutConstraint.activate([
				blurView.topAnchor.constraint(equalTo: topAnchor),
				blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
				blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
				blurView.trailingAnchor.constraint(equalTo: trailingAnchor)
			])
		}

		contentContainer.translatesAutoresizingMaskIntoConstraints = false
		contentContainer.wantsLayer = true
		contentContainer.layer?.cornerRadius = cornerRadius
		contentContainer.layer?.masksToBounds = true
		contentContainer.layer?.borderWidth = 1.0
		addSubview(contentContainer)

		NSLayoutConstraint.activate([
			contentContainer.topAnchor.constraint(equalTo: topAnchor),
			contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
			contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
			contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor)
		])

		refreshAppearance()
	}

	override func layout() {
		super.layout()
		let path = CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		ambientShadowLayer.frame = bounds
		ambientShadowLayer.shadowPath = path
		contactShadowLayer.frame = bounds
		contactShadowLayer.shadowPath = path
		CATransaction.commit()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		refreshAppearance()
	}

	func refreshAppearance() {
		let appearance = self.appearance ?? effectiveAppearance
		let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

		appearance.performAsCurrentDrawingAppearance {
			let surfaceCG = DesignTokens.Colors.surfacePopover.cgColor
			contentContainer.layer?.backgroundColor = surfaceCG
			contentContainer.layer?.borderColor = DesignTokens.Colors.borderPopover.cgColor
			// Opaque-enough fill on shadow casters so Core Animation renders crisp soft shadows.
			let casterColor = (isDark
				? NSColor(srgbRed: 44.0 / 255.0, green: 48.0 / 255.0, blue: 55.0 / 255.0, alpha: 1.0)
				: NSColor.white).cgColor
			ambientShadowLayer.backgroundColor = casterColor
			contactShadowLayer.backgroundColor = casterColor
		}

		if isDark {
			ambientShadowLayer.shadowColor = NSColor.black.cgColor
			ambientShadowLayer.shadowOpacity = 0.50
			ambientShadowLayer.shadowRadius = 20.0
			ambientShadowLayer.shadowOffset = CGSize(width: 0, height: -9)

			contactShadowLayer.shadowColor = NSColor.black.cgColor
			contactShadowLayer.shadowOpacity = 0.28
			contactShadowLayer.shadowRadius = 6.0
			contactShadowLayer.shadowOffset = CGSize(width: 0, height: -2)
		} else {
			let slate = NSColor(srgbRed: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0, alpha: 1.0).cgColor
			ambientShadowLayer.shadowColor = slate
			ambientShadowLayer.shadowOpacity = 0.16
			ambientShadowLayer.shadowRadius = 18.0
			ambientShadowLayer.shadowOffset = CGSize(width: 0, height: -8)

			contactShadowLayer.shadowColor = slate
			contactShadowLayer.shadowOpacity = 0.08
			contactShadowLayer.shadowRadius = 5.0
			contactShadowLayer.shadowOffset = CGSize(width: 0, height: -2)
		}
	}
}

struct RillinkDropdownItem {
	let id: String
	let title: String
	let isSelected: Bool
	let isSeparator: Bool
	let action: (() -> Void)?

	init(id: String, title: String, isSelected: Bool = false, action: @escaping () -> Void) {
		self.id = id
		self.title = title
		self.isSelected = isSelected
		self.isSeparator = false
		self.action = action
	}

	static var separator: RillinkDropdownItem {
		RillinkDropdownItem(separator: true)
	}

	private init(separator: Bool) {
		self.id = UUID().uuidString
		self.title = ""
		self.isSelected = false
		self.isSeparator = separator
		self.action = nil
	}
}

@MainActor final class RillinkDropdownPresenter {

	static let shared = RillinkDropdownPresenter()

	private var activePanel: NSPanel?
	private weak var activeCardView: NSView?
	private var activeDroppedUp = false
	private var outsideMonitor: Any?
	private var localKeyMonitor: Any?
	private weak var activeAnchorView: NSView?
	private var onDismissCallback: (() -> Void)?

	private init() {}

	var isShowing: Bool {
		activePanel != nil
	}

	func dismiss(ifPresentedIn window: NSWindow) -> Bool {
		guard activePanel?.parent === window else {
			return false
		}
		dismiss()
		return true
	}

	func toggle(
		items: [RillinkDropdownItem],
		relativeTo anchorView: NSView,
		alignTrailing: Bool = true,
		minWidth: CGFloat = 172,
		onDismiss: (() -> Void)? = nil
	) {
		if activePanel != nil && activeAnchorView === anchorView {
			dismiss(animated: true)
			return
		}
		show(items: items, relativeTo: anchorView, alignTrailing: alignTrailing, minWidth: minWidth, onDismiss: onDismiss)
	}

	func show(
		items: [RillinkDropdownItem],
		relativeTo anchorView: NSView,
		alignTrailing: Bool = true,
		minWidth: CGFloat = 172,
		onDismiss: (() -> Void)? = nil
	) {
		dismiss(animated: false)

		guard let parentWindow = anchorView.window else {
			return
		}

		activeAnchorView = anchorView
		onDismissCallback = onDismiss

		let appearance = parentWindow.effectiveAppearance

		// Measure menu dimensions to match `.rill-dd-menu` proportions.
		let outerPad: CGFloat = 5.0
		var maxLabelWidth: CGFloat = minWidth - 52
		for item in items where !item.isSeparator {
			let font = NSFont.systemFont(ofSize: 13.0, weight: item.isSelected ? .semibold : .regular)
			let w = ceil((item.title as NSString).size(withAttributes: [.font: font]).width)
			maxLabelWidth = max(maxLabelWidth, w)
		}
		let menuWidth = max(minWidth, maxLabelWidth + 52)
		let rowWidth = menuWidth - outerPad * 2.0

		var totalHeight: CGFloat = outerPad * 2.0
		for item in items {
			totalHeight += item.isSeparator ? 9.0 : 32.0
		}
		if !items.isEmpty {
			totalHeight -= 2.0
		}

		// Generous transparent shadow padding around the floating card so dual-layer CALayer shadows never clip.
		let shadowPadX: CGFloat = 28.0
		let shadowPadTop: CGFloat = 18.0
		let shadowPadBottom: CGFloat = 36.0

		let panelWidth = menuWidth + shadowPadX * 2.0
		let panelHeight = totalHeight + shadowPadTop + shadowPadBottom

		let rootView = NSView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
		rootView.wantsLayer = true
		rootView.appearance = appearance

		let cardFrame = NSRect(x: shadowPadX, y: shadowPadBottom, width: menuWidth, height: totalHeight)
		let cardView = RillinkFloatingCardView(cornerRadius: 10.0, usesBackdropBlur: true)
		cardView.frame = cardFrame
		cardView.appearance = appearance
		cardView.refreshAppearance()
		rootView.addSubview(cardView)
		activeCardView = cardView

		let stack = NSStackView()
		stack.translatesAutoresizingMaskIntoConstraints = false
		stack.orientation = .vertical
		stack.alignment = .leading
		stack.spacing = 2
		stack.edgeInsets = NSEdgeInsets(top: outerPad, left: outerPad, bottom: outerPad, right: outerPad)
		cardView.contentContainer.addSubview(stack)

		for item in items {
			if item.isSeparator {
				let sepWrapper = NSView()
				sepWrapper.translatesAutoresizingMaskIntoConstraints = false
				let line = NSView()
				line.translatesAutoresizingMaskIntoConstraints = false
				line.wantsLayer = true
				appearance.performAsCurrentDrawingAppearance {
					line.layer?.backgroundColor = DesignTokens.Colors.borderHairline.cgColor
				}
				sepWrapper.addSubview(line)
				NSLayoutConstraint.activate([
					sepWrapper.widthAnchor.constraint(equalToConstant: rowWidth),
					sepWrapper.heightAnchor.constraint(equalToConstant: 7),
					line.leadingAnchor.constraint(equalTo: sepWrapper.leadingAnchor, constant: 8),
					line.trailingAnchor.constraint(equalTo: sepWrapper.trailingAnchor, constant: -8),
					line.centerYAnchor.constraint(equalTo: sepWrapper.centerYAnchor),
					line.heightAnchor.constraint(equalToConstant: 1)
				])
				stack.addArrangedSubview(sepWrapper)
			} else {
				let row = RillinkDropdownRowView(title: item.title, isSelected: item.isSelected) { [weak self] in
					self?.dismiss()
					item.action?()
				}
				row.appearance = appearance
				row.translatesAutoresizingMaskIntoConstraints = false
				NSLayoutConstraint.activate([
					row.widthAnchor.constraint(equalToConstant: rowWidth),
					row.heightAnchor.constraint(equalToConstant: 30)
				])
				stack.addArrangedSubview(row)
			}
		}

		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: cardView.contentContainer.topAnchor),
			stack.bottomAnchor.constraint(equalTo: cardView.contentContainer.bottomAnchor),
			stack.leadingAnchor.constraint(equalTo: cardView.contentContainer.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: cardView.contentContainer.trailingAnchor)
		])

		// Anchor card directly below trigger button (offsetting by shadow padding).
		let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
		let anchorInScreen = parentWindow.convertToScreen(anchorInWindow)

		let cardOriginX = alignTrailing ? (anchorInScreen.maxX - menuWidth) : anchorInScreen.minX
		var cardOriginY = anchorInScreen.minY - totalHeight - 6.0
		var droppedUp = false
		if let visibleFrame = parentWindow.screen?.visibleFrame, cardOriginY < visibleFrame.minY + 12 {
			cardOriginY = anchorInScreen.maxY + 6.0
			droppedUp = true
		}

		let targetPanelOrigin = NSPoint(x: cardOriginX - shadowPadX, y: cardOriginY - shadowPadBottom)
		let targetFrame = NSRect(origin: targetPanelOrigin, size: NSSize(width: panelWidth, height: panelHeight))

		let panel = NSPanel(
			contentRect: targetFrame,
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		panel.appearance = appearance
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = false
		panel.level = .popUpMenu
		panel.contentView = rootView
		panel.alphaValue = 1.0

		parentWindow.addChildWindow(panel, ordered: .above)
		panel.orderFront(nil)
		activePanel = panel
		activeDroppedUp = droppedUp

		if !Motion.reduceMotion, let cardLayer = cardView.layer {
			let startTransform = Self.popTransform(for: cardView.bounds, droppedUp: droppedUp, scale: 0.96, shiftY: 5.0)
			cardLayer.opacity = 1.0
			cardLayer.transform = CATransform3DIdentity

			let fadeAnim = CABasicAnimation(keyPath: "opacity")
			fadeAnim.fromValue = 0.0
			fadeAnim.toValue = 1.0
			fadeAnim.duration = 0.14
			fadeAnim.timingFunction = Motion.easeOut
			cardLayer.add(fadeAnim, forKey: "rillink.dd.openOpacity")

			let scaleAnim = CABasicAnimation(keyPath: "transform")
			scaleAnim.fromValue = startTransform
			scaleAnim.toValue = CATransform3DIdentity
			scaleAnim.duration = 0.16
			scaleAnim.timingFunction = Motion.easeOut
			cardLayer.add(scaleAnim, forKey: "rillink.dd.openTransform")
		}

		outsideMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
			guard let self, let panel = self.activePanel else {
				return event
			}
			if event.window === panel, let card = self.activeCardView {
				let pt = card.convert(event.locationInWindow, from: nil)
				if card.bounds.contains(pt) {
					return event
				}
				self.dismiss(animated: true)
				return event
			}
			if let anchor = self.activeAnchorView, event.window === anchor.window {
				let pt = anchor.convert(event.locationInWindow, from: nil)
				if anchor.bounds.contains(pt) {
					self.dismiss(animated: true)
					return nil
				}
			}
			self.dismiss(animated: true)
			return event
		}

		localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			if event.keyCode == 53 { // Escape
				self?.dismiss(animated: true)
				return nil
			}
			return event
		}
	}

	func dismiss(animated: Bool = true) {
		if let monitor = outsideMonitor {
			NSEvent.removeMonitor(monitor)
			outsideMonitor = nil
		}
		if let monitor = localKeyMonitor {
			NSEvent.removeMonitor(monitor)
			localKeyMonitor = nil
		}

		let panelToClose = activePanel
		let cardToClose = activeCardView
		let droppedUp = activeDroppedUp
		activePanel = nil
		activeCardView = nil
		activeAnchorView = nil

		let cb = onDismissCallback
		onDismissCallback = nil
		cb?()

		guard let panel = panelToClose else {
			return
		}

		if animated && !Motion.reduceMotion, let card = cardToClose, let cardLayer = card.layer {
			panel.ignoresMouseEvents = true
			let endTransform = Self.popTransform(for: card.bounds, droppedUp: droppedUp, scale: 0.97, shiftY: 4.0)
			let duration: TimeInterval = 0.13

			CATransaction.begin()
			CATransaction.setCompletionBlock {
				Task { @MainActor in
					panel.parent?.removeChildWindow(panel)
					panel.orderOut(nil)
				}
			}

			let fadeAnim = CABasicAnimation(keyPath: "opacity")
			fadeAnim.fromValue = cardLayer.presentation()?.opacity ?? cardLayer.opacity
			fadeAnim.toValue = 0.0
			fadeAnim.duration = duration
			fadeAnim.timingFunction = Motion.easeOut
			cardLayer.opacity = 0.0
			cardLayer.add(fadeAnim, forKey: "rillink.dd.closeOpacity")

			let transformAnim = CABasicAnimation(keyPath: "transform")
			transformAnim.fromValue = cardLayer.presentation()?.transform ?? cardLayer.transform
			transformAnim.toValue = endTransform
			transformAnim.duration = duration
			transformAnim.timingFunction = Motion.easeOut
			cardLayer.transform = endTransform
			cardLayer.add(transformAnim, forKey: "rillink.dd.closeTransform")

			CATransaction.commit()
		} else {
			panel.parent?.removeChildWindow(panel)
			panel.orderOut(nil)
		}
	}

	private static func popTransform(for bounds: NSRect, droppedUp: Bool, scale: CGFloat, shiftY: CGFloat) -> CATransform3D {
		let anchorX = bounds.maxX
		let anchorY = droppedUp ? bounds.minY : bounds.maxY
		let dy = droppedUp ? -shiftY : shiftY
		var t = CATransform3DMakeTranslation(anchorX, anchorY + dy, 0)
		t = CATransform3DScale(t, scale, scale, 1.0)
		t = CATransform3DTranslate(t, -anchorX, -anchorY, 0)
		return t
	}
}

private final class RillinkDropdownRowView: NSView {

	private let onSelect: () -> Void
	private let checkView = NSImageView()
	private let label = NSTextField(labelWithString: "")
	private var trackingAreaRef: NSTrackingArea?
	private var isHovered = false {
		didSet {
			if isHovered != oldValue {
				effectiveAppearance.performAsCurrentDrawingAppearance {
					let bg = isHovered ? DesignTokens.Colors.surfaceSelection.cgColor : NSColor.clear.cgColor
					Motion.animateHoverLayer(layer, backgroundColor: bg, animated: true)
				}
			}
		}
	}

	init(title: String, isSelected: Bool, onSelect: @escaping () -> Void) {
		self.onSelect = onSelect
		super.init(frame: .zero)

		wantsLayer = true
		layer?.cornerRadius = 6.0

		checkView.translatesAutoresizingMaskIntoConstraints = false
		if isSelected {
			checkView.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Selected")?
				.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.0, weight: .bold))
			checkView.contentTintColor = DesignTokens.Colors.accentAction
		}
		addSubview(checkView)

		label.translatesAutoresizingMaskIntoConstraints = false
		label.stringValue = title
		label.font = NSFont.systemFont(ofSize: 13.0, weight: isSelected ? .semibold : .regular)
		label.textColor = DesignTokens.Colors.textPrimary
		label.lineBreakMode = .byTruncatingTail
		label.isSelectable = false
		addSubview(label)

		NSLayoutConstraint.activate([
			checkView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
			checkView.centerYAnchor.constraint(equalTo: centerYAnchor),
			checkView.widthAnchor.constraint(equalToConstant: 13),
			checkView.heightAnchor.constraint(equalToConstant: 13),

			label.leadingAnchor.constraint(equalTo: checkView.trailingAnchor, constant: 8),
			label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
			label.centerYAnchor.constraint(equalTo: centerYAnchor)
		])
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
			options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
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

	override func mouseUp(with event: NSEvent) {
		let pt = convert(event.locationInWindow, from: nil)
		if bounds.contains(pt) {
			onSelect()
		}
	}
}
