//
//  FocusControlTests.swift
//  RillinkTests
//

import AppKit
import Testing

@testable import Rillink

@MainActor struct FocusControlTests {

	@Test func focusRingShapesMatchControlContours() {
		let capsuleBounds = NSRect(x: 0, y: 0, width: 36, height: 20)
		let capsulePath = RillinkFocusRingShape.capsule.bezierPath(in: capsuleBounds)
		#expect(capsulePath.bounds == capsuleBounds)
		// Corner pixel at (0.5, 0.5) must lie outside a capsule of radius 10pt (unlike a rectangle).
		#expect(!capsulePath.contains(NSPoint(x: 0.5, y: 0.5)))
		#expect(capsulePath.contains(NSPoint(x: 18, y: 10)))

		let circleBounds = NSRect(x: 0, y: 0, width: 44, height: 44)
		let circlePath = RillinkFocusRingShape.circle.bezierPath(in: circleBounds)
		#expect(abs(circlePath.bounds.minX - circleBounds.minX) < 1e-6)
		#expect(abs(circlePath.bounds.minY - circleBounds.minY) < 1e-6)
		#expect(abs(circlePath.bounds.width - circleBounds.width) < 1e-6)
		#expect(abs(circlePath.bounds.height - circleBounds.height) < 1e-6)
		#expect(!circlePath.contains(NSPoint(x: 2, y: 2)))
		#expect(circlePath.contains(NSPoint(x: 22, y: 22)))

		let rectBounds = NSRect(x: 0, y: 0, width: 120, height: 28)
		let roundedPath = RillinkFocusRingShape.roundedRect(7.0).bezierPath(in: rectBounds)
		#expect(roundedPath.bounds == rectBounds)
		#expect(!roundedPath.contains(NSPoint(x: 0.5, y: 0.5)))
		#expect(roundedPath.contains(NSPoint(x: 60, y: 14)))
	}

	@Test func toggleControlUsesCapsuleFocusRingAndSwitchAccessibility() {
		let toggle = RillinkToggleControl(frame: NSRect(x: 0, y: 0, width: 36, height: 20))
		var toggledValue: Bool?
		toggle.onToggle = { newValue in
			toggledValue = newValue
		}
		toggle.update(isOn: false, isEnabled: true, accessibilityLabel: "Refresh feeds on launch", animated: false)

		#expect(toggle.focusRingType == .default)
		#expect(toggle.focusRingShape == .capsule)
		#expect(toggle.focusRingMaskBounds == toggle.bounds)
		#expect(toggle.accessibilityRole() == .checkBox)
		#expect(toggle.accessibilitySubrole() == .switch)
		#expect(toggle.accessibilityLabel() == "Refresh feeds on launch")
		#expect((toggle.accessibilityValue() as? NSNumber)?.boolValue == false)

		#expect(toggle.accessibilityPerformPress() == true)
		#expect(toggle.isOn == true)
		#expect(toggledValue == true)
		#expect((toggle.accessibilityValue() as? NSNumber)?.boolValue == true)

		toggle.update(isOn: true, isEnabled: false, accessibilityLabel: "Refresh feeds on launch", animated: false)
		#expect(toggle.focusRingMaskBounds == .zero)
		#expect(toggle.accessibilityPerformPress() == false)
	}

	@Test func clearNonTextKeyboardFocusClearsButtonsWithoutDisruptingTextFields() {
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let toggle = RillinkToggleControl(frame: NSRect(x: 20, y: 20, width: 36, height: 20))
		let textField = RillinkSettingsNativeTextField(frame: NSRect(x: 20, y: 60, width: 200, height: 28))
		window.contentView?.addSubview(toggle)
		window.contentView?.addSubview(textField)

		#expect(RillinkFocusManager.isNonTextInteractiveControl(toggle) == true)
		#expect(RillinkFocusManager.isNonTextInteractiveControl(textField) == false)

		#expect(window.makeFirstResponder(toggle) == true)
		#expect(window.firstResponder === toggle)

		RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: window)
		#expect(window.firstResponder !== toggle)

		#expect(window.makeFirstResponder(textField) == true)
		let editorBefore = window.firstResponder
		#expect(editorBefore is NSText || editorBefore === textField)

		RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: window)
		#expect(window.firstResponder === editorBefore)
	}

	@Test func settingsNativeTextFieldsUseExteriorRoundedFocusRing() {
		let textField = RillinkSettingsNativeTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
		#expect(textField.focusRingType == .exterior)
		#expect(textField.focusRingMaskBounds == textField.bounds)
		#expect(textField.intrinsicContentSize.height == 28)

		let secureField = RillinkSettingsNativeSecureTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
		#expect(secureField.focusRingType == .exterior)
		#expect(secureField.focusRingMaskBounds == secureField.bounds)
		#expect(secureField.intrinsicContentSize.height == 28)
	}

	@Test func preferencesWindowEnablesKeyViewLoopAndAvoidsSpuriousInitialFocus() {
		let controller = PreferencesWindowController()
		let window = controller.window
		#expect(window != nil)
		#expect(window?.autorecalculatesKeyViewLoop == true)
		#expect(window?.initialFirstResponder == nil)
		#expect(RillinkFocusManager.isNonTextInteractiveControl(window?.firstResponder) == false)

		controller.selectTab(identifier: "Appearance")
		#expect(RillinkFocusManager.isNonTextInteractiveControl(window?.firstResponder) == false)

		controller.selectTab(identifier: "General")
		#expect(RillinkFocusManager.isNonTextInteractiveControl(window?.firstResponder) == false)
	}

	@Test func timelineTableHoverClearsStaleRowsWhenScrolling() {
		let window = TestKeyWindow(
			contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
		scrollView.hasVerticalScroller = true

		let tableView = TimelineTableView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
		let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
		column.width = 320
		tableView.addTableColumn(column)
		tableView.headerView = nil
		tableView.rowHeight = 40
		tableView.intercellSpacing = .zero

		let dataSource = TestTimelineHoverDataSource(rowCount: 20, sectionHeaderRow: 5)
		tableView.dataSource = dataSource
		tableView.delegate = dataSource

		scrollView.documentView = tableView
		window.contentView?.addSubview(scrollView)
		tableView.reloadData()
		scrollView.layoutSubtreeIfNeeded()

		// Position pointer over row 1 (top-down in flipped NSTableView: row 1 is y = 40...80).
		let pointerInTable = NSPoint(x: 100, y: 60)
		window.mockMouseLocation = tableView.convert(pointerInTable, to: nil)
		tableView.refreshArticleHover()

		let row1 = tableView.rowView(atRow: 1, makeIfNecessary: false) as? TimelineTableRowView
		#expect(row1?.isHovered == true)
		#expect(hoveredTimelineRowCount(in: tableView) == 1)

		// Scroll down by 120pt (3 rows) without moving the mouse pointer, simulating mouse-wheel scrolling.
		let clipView = scrollView.contentView
		clipView.scroll(to: NSPoint(x: 0, y: 120))
		scrollView.reflectScrolledClipView(clipView)
		NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clipView)

		// Row 1 must no longer retain hover; row 4 is now beneath the stationary cursor.
		#expect(row1?.isHovered == false)
		let row4 = tableView.rowView(atRow: 4, makeIfNecessary: false) as? TimelineTableRowView
		#expect(row4?.isHovered == true)
		#expect(hoveredTimelineRowCount(in: tableView) == 1)

		// Scroll one more row so section header row 5 moves under the cursor: hover must clear completely.
		clipView.scroll(to: NSPoint(x: 0, y: 160))
		scrollView.reflectScrolledClipView(clipView)
		NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clipView)

		#expect(row4?.isHovered == false)
		#expect(hoveredTimelineRowCount(in: tableView) == 0)

		// Scroll to row 6 (interactive), materialize newly scrolled-in rows via layout, then verify hover.
		clipView.scroll(to: NSPoint(x: 0, y: 200))
		scrollView.reflectScrolledClipView(clipView)
		NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clipView)
		scrollView.layoutSubtreeIfNeeded()
		let row6 = tableView.rowView(atRow: 6, makeIfNecessary: false) as? TimelineTableRowView
		#expect(row6?.isHovered == true)
		#expect(hoveredTimelineRowCount(in: tableView) == 1)

		// An overlapping view (e.g., Magic Plus card / sidebar footer) covering the pointer must clear hover.
		let overlay = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
		window.contentView?.addSubview(overlay)
		tableView.refreshArticleHover()
		#expect(hoveredTimelineRowCount(in: tableView) == 0)
		overlay.removeFromSuperview()
		tableView.refreshArticleHover()
		#expect(hoveredTimelineRowCount(in: tableView) == 1)

		window.mockIsKeyWindow = false
		NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
		#expect(hoveredTimelineRowCount(in: tableView) == 0)
	}

	@Test func sidebarOutlineHoverClearsStaleRowsWhenScrolling() {
		let window = TestKeyWindow(
			contentRect: NSRect(x: 0, y: 0, width: 240, height: 160),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 240, height: 160))
		scrollView.hasVerticalScroller = true

		let outlineView = SidebarOutlineView(frame: NSRect(x: 0, y: 0, width: 240, height: 160))
		let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
		column.width = 240
		outlineView.addTableColumn(column)
		outlineView.outlineTableColumn = column
		outlineView.headerView = nil
		outlineView.rowHeight = 32
		outlineView.intercellSpacing = .zero

		let dataSource = TestSidebarHoverDataSource(itemCount: 20, groupRowIndex: 5)
		outlineView.dataSource = dataSource
		outlineView.delegate = dataSource

		scrollView.documentView = outlineView
		window.contentView?.addSubview(scrollView)
		outlineView.reloadData()
		scrollView.layoutSubtreeIfNeeded()

		// Position pointer over row 1 (y = 32...64).
		let pointerInOutline = NSPoint(x: 80, y: 48)
		window.mockMouseLocation = outlineView.convert(pointerInOutline, to: nil)
		outlineView.refreshRowHover()

		let row1 = outlineView.rowView(atRow: 1, makeIfNecessary: false) as? SidebarTableRowView
		#expect(row1?.isHovered == true)
		#expect(hoveredSidebarRowCount(in: outlineView) == 1)

		// Scroll down by 96pt (3 rows) without moving the pointer.
		let clipView = scrollView.contentView
		clipView.scroll(to: NSPoint(x: 0, y: 96))
		scrollView.reflectScrolledClipView(clipView)
		NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clipView)

		#expect(row1?.isHovered == false)
		let row4 = outlineView.rowView(atRow: 4, makeIfNecessary: false) as? SidebarTableRowView
		#expect(row4?.isHovered == true)
		#expect(hoveredSidebarRowCount(in: outlineView) == 1)

		// Scroll onto group row 5: hover must clear completely.
		clipView.scroll(to: NSPoint(x: 0, y: 128))
		scrollView.reflectScrolledClipView(clipView)
		NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clipView)

		#expect(row4?.isHovered == false)
		#expect(hoveredSidebarRowCount(in: outlineView) == 0)
	}

	@Test func magicPlusQuickSaveRestoresPreviousFirstResponderOnClose() {
		let window = TestKeyWindow(
			contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let container = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
		let timeline = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 480))
		let readerView = TestFocusableReaderView(frame: NSRect(x: 320, y: 0, width: 320, height: 480))
		container.addSubview(timeline)
		container.addSubview(readerView)
		window.contentView = container

		let overlay = MagicPlusOverlayView()
		overlay.install(in: container, anchoredTo: timeline)
		container.layoutSubtreeIfNeeded()

		#expect(window.makeFirstResponder(readerView) == true)
		#expect(window.firstResponder === readerView)

		// Opening and closing the menu without moving focus keeps the reader view as first responder.
		overlay.toggleMenu()
		#expect(overlay.isMenuOpen == true)
		#expect(window.firstResponder === readerView)

		// Switching to Quick Save moves focus to the URL text field inside the overlay.
		overlay.openQuickSaveCard()
		#expect(overlay.isExpanded == true)
		let fieldResponder = window.firstResponder as? NSView
		#expect(fieldResponder != nil)
		#expect(fieldResponder?.isDescendant(of: overlay) == true)

		// Closing the Quick Save card restores keyboard focus back to the reader view.
		overlay.closeAll(animated: false)
		#expect(overlay.isExpanded == false)
		#expect(window.firstResponder === readerView)
	}

	private func hoveredTimelineRowCount(in tableView: NSTableView) -> Int {
		var count = 0
		tableView.enumerateAvailableRowViews { rowView, _ in
			if let timelineRow = rowView as? TimelineTableRowView, timelineRow.isHovered {
				count += 1
			}
		}
		return count
	}

	private func hoveredSidebarRowCount(in outlineView: NSOutlineView) -> Int {
		var count = 0
		outlineView.enumerateAvailableRowViews { rowView, _ in
			if let sidebarRow = rowView as? SidebarTableRowView, sidebarRow.isHovered {
				count += 1
			}
		}
		return count
	}
}

private final class TestKeyWindow: NSWindow {

	var mockIsKeyWindow = true
	var mockMouseLocation = NSPoint.zero

	override var isKeyWindow: Bool {
		mockIsKeyWindow
	}

	override var mouseLocationOutsideOfEventStream: NSPoint {
		mockMouseLocation
	}
}

private final class TestFocusableReaderView: NSView {

	override var acceptsFirstResponder: Bool {
		true
	}
}

@MainActor private final class TestTimelineHoverDataSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {

	let rowCount: Int
	let sectionHeaderRow: Int

	init(rowCount: Int, sectionHeaderRow: Int) {
		self.rowCount = rowCount
		self.sectionHeaderRow = sectionHeaderRow
	}

	func numberOfRows(in tableView: NSTableView) -> Int {
		rowCount
	}

	func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
		let rowView = TimelineTableRowView()
		let isHeader = row == sectionHeaderRow
		rowView.isSectionHeaderRow = isHeader
		rowView.isGroupRowStyle = isHeader
		return rowView
	}

	func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
		if row == sectionHeaderRow {
			return NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 40))
		}
		return TimelineTableCellView(frame: NSRect(x: 0, y: 0, width: 320, height: 40))
	}
}

@MainActor private final class TestSidebarHoverDataSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {

	let items: [NSNumber]
	let groupRowIndex: Int

	init(itemCount: Int, groupRowIndex: Int) {
		self.items = (0..<itemCount).map { NSNumber(value: $0) }
		self.groupRowIndex = groupRowIndex
	}

	func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
		item == nil ? items.count : 0
	}

	func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
		items[index]
	}

	func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
		false
	}

	func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
		(item as? NSNumber)?.intValue == groupRowIndex
	}

	func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
		SidebarTableRowView()
	}

	func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
		NSTableCellView(frame: NSRect(x: 0, y: 0, width: 240, height: 32))
	}
}
