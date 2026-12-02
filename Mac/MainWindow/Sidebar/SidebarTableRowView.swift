//
//  SidebarTableRowView.swift
//  NetNewsWire
//
//  Quiet inset rounded selection and smooth 120ms ease-out hover state for Rillink sidebar rows.
//

import AppKit

final class SidebarTableRowView: NSTableRowView, RillinkHoverableRowView {

	private let highlightLayer = CALayer()
	private(set) var isHovered = false

	var isHoverableRow: Bool {
		!isGroupRowStyle
	}

	override var isGroupRowStyle: Bool {
		didSet {
			if isGroupRowStyle {
				setHovered(false, animated: false)
			}
		}
	}

	override var interiorBackgroundStyle: NSView.BackgroundStyle {
		.normal
	}

	override var selectionHighlightStyle: NSTableView.SelectionHighlightStyle {
		get { .none }
		set {}
	}

	override var isSelected: Bool {
		didSet {
			if isSelected != oldValue {
				updateHighlight(animated: true)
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

	private func commonInit() {
		wantsLayer = true
		highlightLayer.cornerRadius = DesignTokens.Layout.selectionCornerRadius
		highlightLayer.backgroundColor = NSColor.clear.cgColor
		layer?.insertSublayer(highlightLayer, at: 0)
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		// Include the folder disclosure button positioned at 6pt by SidebarOutlineView.
		highlightLayer.frame = bounds.insetBy(dx: 4.0, dy: 0.5)
		CATransaction.commit()
		updateHighlight(animated: false)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateHighlight(animated: false)
	}

	override func resetCursorRects() {
		if !isGroupRowStyle {
			addCursorRect(bounds, cursor: .pointingHand)
		}
	}

	func setHovered(_ hovered: Bool, animated: Bool) {
		let effectiveHovered = hovered && isHoverableRow
		guard isHovered != effectiveHovered else {
			return
		}
		isHovered = effectiveHovered
		updateHighlight(animated: animated)
	}

	override func prepareForReuse() {
		super.prepareForReuse()
		highlightLayer.removeAllAnimations()
		isHovered = false
		updateHighlight(animated: false)
	}

	override func drawSelection(in dirtyRect: NSRect) {
		// Drawn via highlightLayer so macOS 26 never substitutes bright blue source-list pills.
	}

	override func drawBackground(in dirtyRect: NSRect) {
		// Drawn via highlightLayer with 120ms ease-out transitions.
	}

	private func updateHighlight(animated: Bool) {
		guard !isGroupRowStyle else {
			Motion.animateHoverLayer(highlightLayer, backgroundColor: NSColor.clear.cgColor, animated: false)
			return
		}
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bg: CGColor
			if isSelected {
				bg = DesignTokens.Colors.surfaceSelection.cgColor
			} else if isHovered {
				bg = DesignTokens.Colors.surfaceHover.cgColor
			} else {
				bg = NSColor.clear.cgColor
			}
			Motion.animateHoverLayer(highlightLayer, backgroundColor: bg, animated: animated)
		}
	}
}
