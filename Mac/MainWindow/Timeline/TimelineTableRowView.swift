//
//  TimelineTableRowView.swift
//  NetNewsWire
//
//  Rillink V1.0 quiet article list row: pixel-locked inset rounded selection,
//  smooth 120ms ease-out hover highlight, and zero permanent dividers (Sections 3.1, 3.4 & 4.1).
//

import AppKit

final class TimelineTableRowView: NSTableRowView {

	private static let revealAnimationKey = "rillink.timeline.reveal"

	var isLastRow = false
	var isSectionHeaderRow = false {
		didSet {
			if isSectionHeaderRow != oldValue {
				if isSectionHeaderRow {
					isHovered = false
				}
				updateHighlight(animated: false)
				window?.invalidateCursorRects(for: self)
			}
		}
	}
	var isManagementMode = false {
		didSet {
			if isManagementMode != oldValue {
				needsLayout = true
			}
		}
	}

	private var isInteractiveArticleRow: Bool {
		!isSectionHeaderRow && !isGroupRowStyle && cellView != nil
	}

	private let highlightLayer = CALayer()
	private var isHovered = false {
		didSet {
			if isHovered != oldValue {
				updateHighlight(animated: true)
			}
		}
	}

	private var trackingAreaRef: NSTrackingArea?

	override var isOpaque: Bool {
		false
	}

	override var interiorBackgroundStyle: NSView.BackgroundStyle {
		.normal
	}

	override var isEmphasized: Bool {
		didSet {
			cellView?.isEmphasized = isEmphasized
			updateHighlight(animated: false)
		}
	}

	override var isSelected: Bool {
		didSet {
			cellView?.isSelected = isSelected
			if isSelected != oldValue {
				updateHighlight(animated: true)
			}
		}
	}

	init() {
		super.init(frame: NSRect.zero)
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

	private var cellView: TimelineTableCellView? {
		for oneSubview in subviews {
			if let foundView = oneSubview as? TimelineTableCellView {
				return foundView
			}
		}
		return nil
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		needsLayout = true
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		highlightLayer.frame = highlightRect()
		CATransaction.commit()
		updateHighlight(animated: false)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateHighlight(animated: false)
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let existing = trackingAreaRef {
			removeTrackingArea(existing)
		}
		let area = NSTrackingArea(
			rect: bounds,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingAreaRef = area
	}

	override func resetCursorRects() {
		if isInteractiveArticleRow {
			addCursorRect(bounds, cursor: .pointingHand)
		}
	}

	override func mouseEntered(with event: NSEvent) {
		super.mouseEntered(with: event)
		updateHover(at: event.locationInWindow)
	}

	override func mouseMoved(with event: NSEvent) {
		super.mouseMoved(with: event)
		updateHover(at: event.locationInWindow)
	}

	override func mouseExited(with event: NSEvent) {
		super.mouseExited(with: event)
		isHovered = false
	}

	func updateHover(at windowPoint: NSPoint) {
		guard isInteractiveArticleRow, let contentView = window?.contentView else {
			isHovered = false
			return
		}
		// Tracking areas also report movement through rows covered by another view.
		let point = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
		isHovered = contentView.hitTest(point)?.isDescendant(of: self) == true
	}

	override func prepareForReuse() {
		super.prepareForReuse()
		layer?.removeAnimation(forKey: Self.revealAnimationKey)
		isSectionHeaderRow = false
		isHovered = false
		updateHighlight(animated: false)
	}

	func animateReveal() {
		let slide = CABasicAnimation(keyPath: "transform.translation.y")
		slide.fromValue = -8.0
		slide.toValue = 0.0
		slide.duration = Motion.fast

		let fade = CABasicAnimation(keyPath: "opacity")
		fade.fromValue = 0.0
		fade.toValue = 1.0
		fade.duration = Motion.fast

		let reveal = CAAnimationGroup()
		reveal.animations = [slide, fade]
		reveal.duration = Motion.fast
		reveal.timingFunction = Motion.easeOut
		layer?.add(reveal, forKey: Self.revealAnimationKey)
	}

	/// Computes the selection/hover rounded rect clamped to the visible list pane width so
	/// image-less and thumbnail articles share identical inset bounds at every window width.
	private func highlightRect() -> NSRect {
		let visibleWidth: CGFloat
		if let clipView = enclosingScrollView?.contentView, clipView.bounds.width > 0 {
			visibleWidth = min(bounds.width, floor(clipView.bounds.width))
		} else {
			visibleWidth = bounds.width
		}
		guard let cellView, let appearance = cellView.cellAppearance else {
			return NSRect(x: 6.0, y: 2.0, width: max(0.0, visibleWidth - 12.0), height: max(0.0, bounds.height - 4.0))
		}
		let cellMinX = max(0.0, cellView.frame.minX)
		let cellMaxX = min(visibleWidth, cellView.frame.maxX)
		let effectiveCellWidth = max(0.0, cellMaxX - cellMinX)
		let contentInset = appearance.horizontalContentInset(for: effectiveCellWidth)
		let outset: CGFloat = 12.0
		let minX = max(cellMinX + 6.0, cellMinX + contentInset - outset)
		let maxX = min(cellMaxX - 6.0, cellMaxX - contentInset + outset)
		return NSRect(
			x: minX,
			y: 2.0,
			width: max(0.0, maxX - minX),
			height: max(0.0, bounds.height - 4.0)
		)
	}

	override func drawSelection(in dirtyRect: NSRect) {
		// Drawn via highlightLayer with selectionHighlightStyle = .none so macOS 26 never overlays system blue.
	}

	override func drawBackground(in dirtyRect: NSRect) {
		// Drawn via highlightLayer with unified 120ms ease-out hover transitions.
	}

	override func drawSeparator(in dirtyRect: NSRect) {
		// Whitespace over Dividers (Section 3.1).
	}

	private func updateHighlight(animated: Bool) {
		guard isInteractiveArticleRow else {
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
