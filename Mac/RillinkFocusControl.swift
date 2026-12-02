//
//  RillinkFocusControl.swift
//  NetNewsWire
//
//  Native macOS focus-ring & interaction-state infrastructure shared across Settings
//  and Main Window custom AppKit controls.
//
//  Design principles:
//  - Rely on AppKit's native focus management (`focusRingType = .default`, `drawFocusRingMask()`,
//    `NSApp.isFullKeyboardAccessEnabled`, window key-view loop, and `NSColor.keyboardFocusIndicatorColor`)
//    rather than globally disabling focus rings or drawing non-native fake outlines.
//  - Never leave a persistent focus ring after ordinary mouse clicks on buttons/toggles/pickers.
//  - Match each control's exact visual contour (capsule, circle, rounded rectangle).
//  - Distinguish Normal, Hover, Pressed, Selected/On, Disabled, and Keyboard Focus states cleanly.
//

import AppKit

/// Contour shape used by AppKit's native focus ring mask (`drawFocusRingMask()`).
enum RillinkFocusRingShape: Equatable {
	case capsule
	case circle
	case roundedRect(CGFloat)

	func bezierPath(in bounds: NSRect) -> NSBezierPath {
		switch self {
		case .capsule:
			let radius = min(bounds.width, bounds.height) / 2.0
			return NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
		case .circle:
			let side = min(bounds.width, bounds.height)
			let rect = NSRect(
				x: bounds.midX - side / 2.0,
				y: bounds.midY - side / 2.0,
				width: side,
				height: side
			)
			return NSBezierPath(ovalIn: rect)
		case .roundedRect(let radius):
			let clamped = min(radius, min(bounds.width, bounds.height) / 2.0)
			return NSBezierPath(roundedRect: bounds, xRadius: clamped, yRadius: clamped)
		}
	}
}

/// Shared AppKit focus helpers to keep keyboard focus crisp and prevent lingering focus rings on mouse clicks.
@MainActor enum RillinkFocusManager {

	/// Returns `true` when the responder is a non-text interactive control (button, switch, segmented control, popup)
	/// whose focus ring should only persist during keyboard navigation — never lingering after a mouse click.
	static func isNonTextInteractiveControl(_ responder: NSResponder?) -> Bool {
		guard let responder else {
			return false
		}
		if responder is NSText || responder is NSTextField {
			return false
		}
		return responder is NSButton || responder is NSSwitch || responder is NSSegmentedControl
	}

	/// Clears lingering keyboard focus from non-text interactive controls when the user switches to pointer input.
	/// Leaves active text editing (`NSText` / `NSTextField`) untouched so standard AppKit text-field click handling works naturally.
	static func clearNonTextKeyboardFocusIfNeeded(in window: NSWindow?) {
		guard let window else {
			return
		}
		if isNonTextInteractiveControl(window.firstResponder) {
			window.makeFirstResponder(nil)
		}
	}

	/// Returns `true` if the view currently holds active keyboard focus in a key window.
	static func isKeyboardFocused(_ view: NSView) -> Bool {
		guard let window = view.window, window.isKeyWindow else {
			return false
		}
		return window.firstResponder === view
	}

	/// Dynamic system focus highlight color following macOS System Accent Color and Light/Dark Mode.
	static func focusIndicatorColor(alpha: CGFloat = 0.82) -> NSColor {
		NSColor.keyboardFocusIndicatorColor.withAlphaComponent(alpha)
	}
}

/// Borderless button cell that disables AppKit's default dark-gray rectangular press highlight
/// while still tracking `isHighlighted` for custom Hover/Pressed visuals and native `performClick` keyboard activation.
final class RillinkInteractiveButtonCell: NSButtonCell {

	override init(textCell string: String) {
		super.init(textCell: string)
		configureCell()
	}

	override init(imageCell image: NSImage?) {
		super.init(imageCell: image)
		configureCell()
	}

	required init(coder: NSCoder) {
		super.init(coder: coder)
		configureCell()
	}

	private func configureCell() {
		isBordered = false
		highlightsBy = []
		showsStateBy = []
	}

	override var isHighlighted: Bool {
		didSet {
			if isHighlighted != oldValue, let button = controlView as? RillinkInteractiveButton {
				button.handleCellHighlightChanged(isHighlighted)
			}
		}
	}
}

/// Base class for custom layer-backed interactive macOS buttons, toggles, pills, tabs, and dropdown triggers.
///
/// Provides:
/// - Exact-contour native macOS Focus Ring (`drawFocusRingMask()`) following system Accent Color & Light/Dark Mode
/// - Automatic key-view-loop participation honoring macOS Keyboard Navigation (`NSApp.isFullKeyboardAccessEnabled`)
/// - Zero persistent focus ring after ordinary mouse clicks
/// - Distinct Hover, Pressed, Disabled, and Keyboard Focus state tracking
/// - Automatic hover/press cleanup when window resigns key or control is disabled
/// - Pointing-hand cursor via `resetCursorRects()` (no `NSCursor.push/pop` leaks)
@MainActor class RillinkInteractiveButton: NSButton {

	override class var cellClass: AnyClass? {
		get { RillinkInteractiveButtonCell.self }
		set {}
	}

	/// Contour used by AppKit's native focus ring renderer.
	var focusRingShape: RillinkFocusRingShape = .roundedRect(6.0) {
		didSet {
			if focusRingShape != oldValue {
				noteFocusRingMaskChanged()
			}
		}
	}

	/// Whether to show `.pointingHand` cursor when enabled.
	var usesPointingHandCursor: Bool = true {
		didSet {
			if usesPointingHandCursor != oldValue {
				window?.invalidateCursorRects(for: self)
			}
		}
	}

	/// Current pointer hover state (automatically cleared on disable or window deactivation).
	private(set) var isHovered: Bool = false {
		didSet {
			if isHovered != oldValue {
				visualStateDidChange(animated: true)
			}
		}
	}

	/// Current pressed state (mouse down inside bounds or Spacebar activation).
	private(set) var isPressed: Bool = false {
		didSet {
			if isPressed != oldValue {
				visualStateDidChange(animated: false)
			}
		}
	}

	/// `true` when this control is the active first responder inside a key window.
	var isKeyboardFocused: Bool {
		RillinkFocusManager.isKeyboardFocused(self)
	}

	private var trackingAreaRef: NSTrackingArea?
	nonisolated(unsafe) private var windowObservers = [NSObjectProtocol]()

	override var isEnabled: Bool {
		didSet {
			if isEnabled != oldValue {
				if !isEnabled {
					isHovered = false
					isPressed = false
					if window?.firstResponder === self {
						window?.makeFirstResponder(nil)
					}
				}
				window?.invalidateCursorRects(for: self)
				noteFocusRingMaskChanged()
				visualStateDidChange(animated: false)
			}
		}
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		configureInteractiveButton()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		configureInteractiveButton()
	}

	deinit {
		let observers = windowObservers
		windowObservers.removeAll()
		for observer in observers {
			NotificationCenter.default.removeObserver(observer)
		}
	}

	private func configureInteractiveButton() {
		if !(cell is RillinkInteractiveButtonCell) {
			let savedImageHugsTitle = imageHugsTitle
			let replacementCell = RillinkInteractiveButtonCell(textCell: title)
			replacementCell.image = image
			replacementCell.imagePosition = imagePosition
			replacementCell.font = font
			cell = replacementCell
			imageHugsTitle = savedImageHugsTitle
		}
		isBordered = false
		focusRingType = .default
		wantsLayer = true
	}

	/// Override in subclasses to update colors/layers for Normal, Hover, Pressed, Selected/On, Disabled, and Keyboard Focus.
	func visualStateDidChange(animated: Bool) {
		// Subclasses implement custom visual state transitions.
	}

	/// Allows subclasses with custom mouse tracking (e.g. long-press or immediate-open menus) to drive `isPressed`.
	func setPressedState(_ pressed: Bool) {
		isPressed = pressed
	}

	/// Clears hover state (for example when a menu opens or window deactivates).
	func resetTransientPointerStates(animated: Bool = false) {
		let changed = isHovered || isPressed
		isHovered = false
		isPressed = false
		if changed {
			visualStateDidChange(animated: animated)
		}
	}

	fileprivate func handleCellHighlightChanged(_ highlighted: Bool) {
		isPressed = highlighted
	}

	// MARK: - Native Focus Ring Geometry

	override var focusRingMaskBounds: NSRect {
		guard isEnabled, !isHiddenOrHasHiddenAncestor, bounds.width > 0, bounds.height > 0 else {
			return .zero
		}
		return bounds
	}

	override func drawFocusRingMask() {
		guard isEnabled, !isHiddenOrHasHiddenAncestor, bounds.width > 0, bounds.height > 0 else {
			return
		}
		focusRingShape.bezierPath(in: bounds).fill()
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		noteFocusRingMaskChanged()
	}

	// MARK: - Responder & Window Activation Lifecycle

	override func becomeFirstResponder() -> Bool {
		let accepted = super.becomeFirstResponder()
		if accepted {
			noteFocusRingMaskChanged()
			visualStateDidChange(animated: false)
		}
		return accepted
	}

	override func resignFirstResponder() -> Bool {
		let resigned = super.resignFirstResponder()
		if resigned {
			noteFocusRingMaskChanged()
			visualStateDidChange(animated: false)
		}
		return resigned
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		removeWindowObservers()
		if newWindow == nil {
			isHovered = false
			isPressed = false
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		installWindowObservers()
		visualStateDidChange(animated: false)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		visualStateDidChange(animated: false)
	}

	// MARK: - Pointer & Tracking Area Handling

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
		if isEnabled && usesPointingHandCursor {
			addCursorRect(bounds, cursor: .pointingHand)
		}
	}

	override func mouseEntered(with event: NSEvent) {
		super.mouseEntered(with: event)
		guard isEnabled else {
			return
		}
		isHovered = true
	}

	override func mouseExited(with event: NSEvent) {
		super.mouseExited(with: event)
		isHovered = false
	}

	override func mouseDown(with event: NSEvent) {
		// Prevent a lingering keyboard focus ring when switching back to mouse interaction.
		RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: window)
		guard isEnabled else {
			return
		}
		super.mouseDown(with: event)
		// Ensure pressed state never lingers after tracking completes.
		isPressed = false
	}

	// MARK: - Window Observation

	private func installWindowObservers() {
		removeWindowObservers()
		guard let window else {
			return
		}
		let resignObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didResignKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				self?.resetTransientPointerStates(animated: false)
				self?.visualStateDidChange(animated: false)
			}
		}
		let becomeObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didBecomeKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				self?.visualStateDidChange(animated: false)
			}
		}
		windowObservers = [resignObserver, becomeObserver]
	}

	private func removeWindowObservers() {
		for observer in windowObservers {
			NotificationCenter.default.removeObserver(observer)
		}
		windowObservers.removeAll()
	}
}

// MARK: - Padded Native Text Fields (Exterior 7pt Rounded Focus Ring)

/// Custom `NSTextFieldCell` with symmetric interior padding so the outer 7pt rounded container
/// acts as the full hit target AND receives AppKit's native exterior focus ring cleanly.
final class RillinkPaddedTextFieldCell: NSTextFieldCell {

	var textInsets = NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9)

	private func insetRect(for bounds: NSRect) -> NSRect {
		var rect = bounds
		rect.origin.x += textInsets.left
		rect.origin.y += textInsets.top
		rect.size.width = max(0, rect.size.width - textInsets.left - textInsets.right)
		rect.size.height = max(0, rect.size.height - textInsets.top - textInsets.bottom)
		return rect
	}

	override func cellSize(forBounds rect: NSRect) -> NSSize {
		var size = super.cellSize(forBounds: rect)
		size.width += textInsets.left + textInsets.right
		size.height += textInsets.top + textInsets.bottom
		return size
	}

	override func drawingRect(forBounds rect: NSRect) -> NSRect {
		super.drawingRect(forBounds: insetRect(for: rect))
	}

	override func titleRect(forBounds rect: NSRect) -> NSRect {
		super.titleRect(forBounds: insetRect(for: rect))
	}

	override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
		super.edit(withFrame: insetRect(for: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
	}

	override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
		super.select(withFrame: insetRect(for: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
	}
}

/// Custom `NSSecureTextFieldCell` mirroring `RillinkPaddedTextFieldCell` for secure inputs.
final class RillinkPaddedSecureTextFieldCell: NSSecureTextFieldCell {

	var textInsets = NSEdgeInsets(top: 6, left: 9, bottom: 6, right: 9)

	private func insetRect(for bounds: NSRect) -> NSRect {
		var rect = bounds
		rect.origin.x += textInsets.left
		rect.origin.y += textInsets.top
		rect.size.width = max(0, rect.size.width - textInsets.left - textInsets.right)
		rect.size.height = max(0, rect.size.height - textInsets.top - textInsets.bottom)
		return rect
	}

	override func cellSize(forBounds rect: NSRect) -> NSSize {
		var size = super.cellSize(forBounds: rect)
		size.width += textInsets.left + textInsets.right
		size.height += textInsets.top + textInsets.bottom
		return size
	}

	override func drawingRect(forBounds rect: NSRect) -> NSRect {
		super.drawingRect(forBounds: insetRect(for: rect))
	}

	override func titleRect(forBounds rect: NSRect) -> NSRect {
		super.titleRect(forBounds: insetRect(for: rect))
	}

	override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
		super.edit(withFrame: insetRect(for: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
	}

	override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
		super.select(withFrame: insetRect(for: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
	}
}

/// Native `NSTextField` styled as Rillink `.setting-input` with 7pt rounded outer contour,
/// subtle hover border feedback, and native AppKit exterior focus ring around the outer border.
@MainActor final class RillinkSettingsNativeTextField: NSTextField {

	override class var cellClass: AnyClass? {
		get { RillinkPaddedTextFieldCell.self }
		set {}
	}

	private let cornerRadius: CGFloat = 7.0
	private var trackingAreaRef: NSTrackingArea?
	nonisolated(unsafe) private var windowObservers = [NSObjectProtocol]()
	private var isHovered = false {
		didSet {
			if isHovered != oldValue {
				applyStyle(animated: true)
			}
		}
	}

	deinit {
		for observer in windowObservers {
			NotificationCenter.default.removeObserver(observer)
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
		isBordered = false
		isBezeled = false
		drawsBackground = false
		focusRingType = .exterior
		usesSingleLineMode = true
		maximumNumberOfLines = 1
		lineBreakMode = .byTruncatingTail
		cell?.wraps = false
		cell?.isScrollable = true
		font = NSFont.systemFont(ofSize: 12)
		textColor = DesignTokens.Colors.textPrimary

		wantsLayer = true
		layer?.cornerRadius = cornerRadius
		layer?.borderWidth = 1.0
		applyStyle(animated: false)
	}

	override var intrinsicContentSize: NSSize {
		NSSize(width: NSView.noIntrinsicMetric, height: 28)
	}

	override var focusRingMaskBounds: NSRect {
		bounds
	}

	override func drawFocusRingMask() {
		RillinkFocusRingShape.roundedRect(cornerRadius).bezierPath(in: bounds).fill()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyStyle(animated: false)
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		removeWindowObservers()
		if newWindow == nil {
			isHovered = false
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		installWindowObservers()
		applyStyle(animated: false)
	}

	private func installWindowObservers() {
		removeWindowObservers()
		guard let window else {
			return
		}
		let resignObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didResignKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				self?.isHovered = false
				self?.applyStyle(animated: false)
			}
		}
		let becomeObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didBecomeKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				self?.applyStyle(animated: false)
			}
		}
		windowObservers = [resignObserver, becomeObserver]
	}

	private func removeWindowObservers() {
		for observer in windowObservers {
			NotificationCenter.default.removeObserver(observer)
		}
		windowObservers.removeAll()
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
	}

	override func mouseExited(with event: NSEvent) {
		super.mouseExited(with: event)
		isHovered = false
	}

	override func becomeFirstResponder() -> Bool {
		let ok = super.becomeFirstResponder()
		if ok {
			applyStyle(animated: false)
		}
		return ok
	}

	override func textDidEndEditing(_ notification: Notification) {
		super.textDidEndEditing(notification)
		applyStyle(animated: false)
	}

	private func applyStyle(animated: Bool) {
		textColor = DesignTokens.Colors.textPrimary
		let isEditing = currentEditor() != nil && (window?.isKeyWindow ?? false)
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bg = DesignTokens.Colors.surfaceCanvas.cgColor
			let border = (isHovered || isEditing)
				? DesignTokens.Colors.borderPopover.cgColor
				: DesignTokens.Colors.borderHairline.cgColor
			Motion.animateHoverLayer(layer, backgroundColor: bg, borderColor: border, animated: animated)
		}
	}
}

/// Native `NSSecureTextField` styled as Rillink `.setting-input` with 7pt rounded outer contour,
/// subtle hover border feedback, and native AppKit exterior focus ring around the outer border.
@MainActor final class RillinkSettingsNativeSecureTextField: NSSecureTextField {

	override class var cellClass: AnyClass? {
		get { RillinkPaddedSecureTextFieldCell.self }
		set {}
	}

	private let cornerRadius: CGFloat = 7.0
	private var trackingAreaRef: NSTrackingArea?
	nonisolated(unsafe) private var windowObservers = [NSObjectProtocol]()
	private var isHovered = false {
		didSet {
			if isHovered != oldValue {
				applyStyle(animated: true)
			}
		}
	}

	deinit {
		for observer in windowObservers {
			NotificationCenter.default.removeObserver(observer)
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
		isBordered = false
		isBezeled = false
		drawsBackground = false
		focusRingType = .exterior
		usesSingleLineMode = true
		maximumNumberOfLines = 1
		lineBreakMode = .byTruncatingTail
		cell?.wraps = false
		cell?.isScrollable = true
		font = NSFont.systemFont(ofSize: 12)
		textColor = DesignTokens.Colors.textPrimary

		wantsLayer = true
		layer?.cornerRadius = cornerRadius
		layer?.borderWidth = 1.0
		applyStyle(animated: false)
	}

	override var intrinsicContentSize: NSSize {
		NSSize(width: NSView.noIntrinsicMetric, height: 28)
	}

	override var focusRingMaskBounds: NSRect {
		bounds
	}

	override func drawFocusRingMask() {
		RillinkFocusRingShape.roundedRect(cornerRadius).bezierPath(in: bounds).fill()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyStyle(animated: false)
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		removeWindowObservers()
		if newWindow == nil {
			isHovered = false
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		installWindowObservers()
		applyStyle(animated: false)
	}

	private func installWindowObservers() {
		removeWindowObservers()
		guard let window else {
			return
		}
		let resignObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didResignKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				self?.isHovered = false
				self?.applyStyle(animated: false)
			}
		}
		let becomeObserver = NotificationCenter.default.addObserver(
			forName: NSWindow.didBecomeKeyNotification,
			object: window,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor [weak self] in
				self?.applyStyle(animated: false)
			}
		}
		windowObservers = [resignObserver, becomeObserver]
	}

	private func removeWindowObservers() {
		for observer in windowObservers {
			NotificationCenter.default.removeObserver(observer)
		}
		windowObservers.removeAll()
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
	}

	override func mouseExited(with event: NSEvent) {
		super.mouseExited(with: event)
		isHovered = false
	}

	override func becomeFirstResponder() -> Bool {
		let ok = super.becomeFirstResponder()
		if ok {
			applyStyle(animated: false)
		}
		return ok
	}

	override func textDidEndEditing(_ notification: Notification) {
		super.textDidEndEditing(notification)
		applyStyle(animated: false)
	}

	private func applyStyle(animated: Bool) {
		textColor = DesignTokens.Colors.textPrimary
		let isEditing = currentEditor() != nil && (window?.isKeyWindow ?? false)
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bg = DesignTokens.Colors.surfaceCanvas.cgColor
			let border = (isHovered || isEditing)
				? DesignTokens.Colors.borderPopover.cgColor
				: DesignTokens.Colors.borderHairline.cgColor
			Motion.animateHoverLayer(layer, backgroundColor: bg, borderColor: border, animated: animated)
		}
	}
}

// MARK: - Centralized Table Hover Tracking

/// Row view participating in single-owner table-level hover tracking so scroll-wheel movement,
/// row recycling, overlays, and window deactivation never leave stale hover highlights behind.
@MainActor protocol RillinkHoverableRowView: NSTableRowView {
	var isHoverableRow: Bool { get }
	func setHovered(_ hovered: Bool, animated: Bool)
}

/// Manages pointer hover for an `NSTableView` / `NSOutlineView` from a single tracking area and
/// synchronizes hover state across scrolling, geometry changes, window activation, and menus.
@MainActor final class RillinkTableHoverTracker: NSObject {

	private weak var tableView: NSTableView?
	private weak var hoveredRowView: (any RillinkHoverableRowView)?
	private var trackingAreaRef: NSTrackingArea?
	private var isScheduledRefreshPending = false
	private var needsRefreshAfterLayout = false

	init(tableView: NSTableView) {
		self.tableView = tableView
		super.init()
	}

	deinit {
		NotificationCenter.default.removeObserver(self)
	}

	func updateTrackingAreas() {
		guard let tableView else {
			return
		}
		if let existing = trackingAreaRef {
			tableView.removeTrackingArea(existing)
		}
		let area = NSTrackingArea(
			rect: tableView.bounds,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
			owner: tableView,
			userInfo: nil
		)
		tableView.addTrackingArea(area)
		trackingAreaRef = area
	}

	func attachObservers() {
		detachObservers()
		guard let tableView else {
			return
		}

		let center = NotificationCenter.default

		if let scrollView = tableView.enclosingScrollView {
			let clipView = scrollView.contentView
			clipView.postsBoundsChangedNotifications = true
			clipView.postsFrameChangedNotifications = true
			center.addObserver(self, selector: #selector(handleScrollOrGeometryChange(_:)), name: NSView.boundsDidChangeNotification, object: clipView)
			center.addObserver(self, selector: #selector(handleScrollOrGeometryChange(_:)), name: NSView.frameDidChangeNotification, object: clipView)
			center.addObserver(self, selector: #selector(handleScrollOrGeometryChange(_:)), name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
			center.addObserver(self, selector: #selector(handleScrollOrGeometryChange(_:)), name: NSScrollView.didLiveScrollNotification, object: scrollView)
			center.addObserver(self, selector: #selector(handleScrollOrGeometryChange(_:)), name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
		}

		if let window = tableView.window {
			center.addObserver(self, selector: #selector(handleWindowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: window)
			center.addObserver(self, selector: #selector(handleWindowDidBecomeKey(_:)), name: NSWindow.didBecomeKeyNotification, object: window)
		}

		center.addObserver(self, selector: #selector(handleMenuDidEndTracking(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
	}

	func detachObservers() {
		NotificationCenter.default.removeObserver(self)
	}

	func updateHover(atWindowPoint windowPoint: NSPoint, animated: Bool) {
		guard let tableView,
			  let window = tableView.window,
			  window.isKeyWindow,
			  !tableView.isHiddenOrHasHiddenAncestor,
			  let contentView = window.contentView else {
			clearHover(animated: animated)
			return
		}

		let localPoint = tableView.convert(windowPoint, from: nil)
		guard tableView.visibleRect.contains(localPoint) else {
			clearHover(animated: animated)
			return
		}

		let rowIndex = tableView.row(at: localPoint)
		guard rowIndex >= 0 else {
			clearHover(animated: animated)
			return
		}

		guard let rowView = tableView.rowView(atRow: rowIndex, makeIfNecessary: false) else {
			clearHover(animated: animated)
			needsRefreshAfterLayout = true
			scheduleRefreshAfterLayout()
			return
		}

		guard let candidate = rowView as? (any RillinkHoverableRowView),
			  candidate.isHoverableRow else {
			clearHover(animated: animated)
			return
		}

		// Reject rows covered by overlapping views (e.g., Magic Plus card/FAB, sidebar footer, scrollers).
		let hitPoint = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
		guard let hitView = contentView.hitTest(hitPoint), hitView.isDescendant(of: tableView) else {
			clearHover(animated: animated)
			return
		}

		needsRefreshAfterLayout = false
		setHoveredRow(candidate, animated: animated)
	}

	func didLayout() {
		guard needsRefreshAfterLayout else {
			return
		}
		needsRefreshAfterLayout = false
		refreshHover(animated: false)
	}

	func refreshHover(animated: Bool = false) {
		guard let window = tableView?.window else {
			clearHover(animated: animated)
			return
		}
		updateHover(atWindowPoint: window.mouseLocationOutsideOfEventStream, animated: animated)
	}

	func scheduleRefreshAfterLayout() {
		guard !isScheduledRefreshPending else {
			return
		}
		isScheduledRefreshPending = true
		DispatchQueue.main.async { [weak self] in
			guard let self else {
				return
			}
			self.isScheduledRefreshPending = false
			self.refreshHover(animated: false)
		}
	}

	func clearHover(animated: Bool) {
		setHoveredRow(nil, animated: animated)
	}

	private func setHoveredRow(_ newRow: (any RillinkHoverableRowView)?, animated: Bool) {
		if let previous = hoveredRowView, previous !== newRow {
			previous.setHovered(false, animated: animated)
		}
		hoveredRowView = newRow
		newRow?.setHovered(true, animated: animated)
	}

	@objc private func handleScrollOrGeometryChange(_ notification: Notification) {
		refreshHover(animated: false)
	}

	@objc private func handleWindowDidResignKey(_ notification: Notification) {
		clearHover(animated: false)
	}

	@objc private func handleWindowDidBecomeKey(_ notification: Notification) {
		refreshHover(animated: false)
	}

	@objc private func handleMenuDidEndTracking(_ notification: Notification) {
		refreshHover(animated: false)
	}
}
