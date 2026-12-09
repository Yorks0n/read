//
//  SidebarOutlineView.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 11/17/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import RSCore
import RSTree

final class SidebarOutlineView: NSOutlineView {

	weak var keyboardDelegate: KeyboardDelegate?
	private lazy var hoverTracker = RillinkTableHoverTracker(tableView: self)

	func refreshRowHover() {
		hoverTracker.refreshHover(animated: true)
	}

	// MARK: NSView

	override func viewWillMove(toSuperview newSuperview: NSView?) {
		super.viewWillMove(toSuperview: newSuperview)
		if newSuperview == nil {
			hoverTracker.clearHover(animated: false)
			hoverTracker.detachObservers()
		}
	}

	override func viewDidMoveToSuperview() {
		super.viewDidMoveToSuperview()
		hoverTracker.attachObservers()
	}

	override func viewWillMove(toWindow newWindow: NSWindow?) {
		super.viewWillMove(toWindow: newWindow)
		if newWindow == nil {
			hoverTracker.clearHover(animated: false)
			hoverTracker.detachObservers()
		}
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		hoverTracker.attachObservers()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		hoverTracker.updateTrackingAreas()
	}

	override func mouseEntered(with event: NSEvent) {
		super.mouseEntered(with: event)
		hoverTracker.updateHover(atWindowPoint: event.locationInWindow, animated: true)
	}

	override func mouseMoved(with event: NSEvent) {
		super.mouseMoved(with: event)
		hoverTracker.updateHover(atWindowPoint: event.locationInWindow, animated: true)
	}

	override func mouseExited(with event: NSEvent) {
		super.mouseExited(with: event)
		hoverTracker.clearHover(animated: true)
	}

	override func layout() {
		super.layout()
		hoverTracker.didLayout()
	}

	// MARK: NSTableView / NSOutlineView

	override func reloadData() {
		hoverTracker.clearHover(animated: false)
		super.reloadData()
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func reloadItem(_ item: Any?, reloadChildren: Bool) {
		super.reloadItem(item, reloadChildren: reloadChildren)
		if reloadChildren {
			hoverTracker.scheduleRefreshAfterLayout()
		}
	}

	override func noteNumberOfRowsChanged() {
		super.noteNumberOfRowsChanged()
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func insertItems(at indexes: IndexSet, inParent parent: Any?, withAnimation animationOptions: NSTableView.AnimationOptions = []) {
		super.insertItems(at: indexes, inParent: parent, withAnimation: animationOptions)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func removeItems(at indexes: IndexSet, inParent parent: Any?, withAnimation animationOptions: NSTableView.AnimationOptions = []) {
		super.removeItems(at: indexes, inParent: parent, withAnimation: animationOptions)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func moveItem(at oldIndex: Int, inParent oldParent: Any?, to newIndex: Int, inParent newParent: Any?) {
		super.moveItem(at: oldIndex, inParent: oldParent, to: newIndex, inParent: newParent)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func expandItem(_ item: Any?, expandChildren: Bool) {
		super.expandItem(item, expandChildren: expandChildren)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func collapseItem(_ item: Any?, collapseChildren: Bool) {
		super.collapseItem(item, collapseChildren: collapseChildren)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
		var frame = super.frameOfCell(atColumn: column, row: row)
		let horizontalPad: CGFloat = 20.0

		guard let node = item(atRow: row) as? Node else {
			return frame
		}

		// Group headers (`RILLINK`, `SUBSCRIPTIONS`) and top-level smart feeds align to the 20pt left/right rail.
		if node.isGroupItem || node.representedObject is PseudoFeed {
			frame.origin.x = horizontalPad
			frame.size.width = max(0, bounds.width - horizontalPad * 2.0)
			return frame
		}

		// Nested feeds & folders under Accounts: keep 20pt base left rail + clean indentation per folder depth.
		let level = max(0, self.level(forRow: row) - 1)
		let leading = horizontalPad + CGFloat(level) * 14.0
		frame.origin.x = leading
		frame.size.width = max(0, bounds.width - leading - horizontalPad)
		return frame
	}

	override func frameOfOutlineCell(atRow row: Int) -> NSRect {
		guard let node = item(atRow: row) as? Node else {
			return .zero
		}
		if node.isGroupItem || node.representedObject is PseudoFeed {
			return .zero
		}
		var rect = super.frameOfOutlineCell(atRow: row)
		if rect.width > 0 {
			let level = max(0, self.level(forRow: row) - 1)
			rect.origin.x = 6.0 + CGFloat(level) * 14.0
		}
		return rect
	}

	// MARK: NSResponder

	override func mouseDown(with event: NSEvent) {
		// AppKit does not automatically move firstResponder to an NSOutlineView when selectionHighlightStyle == .none.
		window?.makeFirstResponderUnlessDescendantIsFirstResponder(self)
		super.mouseDown(with: event)
	}

	override func keyDown(with event: NSEvent) {
		if keyboardDelegate?.keydown(event, in: self) ?? false {
			return
		}
		super.keyDown(with: event)
	}
}
