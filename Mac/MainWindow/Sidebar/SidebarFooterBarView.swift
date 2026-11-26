//
//  SidebarFooterBarView.swift
//  NetNewsWire
//
//  Minimal sidebar footer bar with quiet Settings trigger (`⚙︎`).
//

import AppKit

final class SidebarFooterBarView: NSView {

	var onAddSubscription: (() -> Void)?
	var onOpenSettings: (() -> Void)?

	private let topHairline = NSView()
	private let settingsButton = SidebarFooterHoverButton()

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

	private func commonInit() {
		wantsLayer = true

		topHairline.wantsLayer = true
		topHairline.translatesAutoresizingMaskIntoConstraints = false
		addSubview(topHairline)

		settingsButton.translatesAutoresizingMaskIntoConstraints = false
		settingsButton.isBordered = false
		settingsButton.wantsLayer = true
		settingsButton.layer?.cornerRadius = 6.0
		settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: NSLocalizedString("Settings", comment: "Settings"))?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular))
		settingsButton.toolTip = NSLocalizedString("Settings… (⌘,)", comment: "Settings tooltip")
		settingsButton.target = self
		settingsButton.action = #selector(settingsButtonClicked(_:))
		addSubview(settingsButton)

		NSLayoutConstraint.activate([
			heightAnchor.constraint(equalToConstant: 38),

			topHairline.topAnchor.constraint(equalTo: topAnchor),
			topHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
			topHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
			topHairline.heightAnchor.constraint(equalToConstant: 1),

			settingsButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
			settingsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
			settingsButton.widthAnchor.constraint(equalToConstant: 26),
			settingsButton.heightAnchor.constraint(equalToConstant: 26)
		])

		applyColors()
	}

	private func applyColors() {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			layer?.backgroundColor = DesignTokens.Colors.surfaceSidebar.cgColor
			topHairline.layer?.backgroundColor = DesignTokens.Colors.borderHairline.cgColor
		}
		settingsButton.contentTintColor = DesignTokens.Colors.textSecondary
	}

	@objc private func settingsButtonClicked(_ sender: Any?) {
		onOpenSettings?()
	}
}

private final class SidebarFooterHoverButton: NSButton {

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
