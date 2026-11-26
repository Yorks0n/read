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

	// MARK: NSTableView

	override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
		var frame = super.frameOfCell(atColumn: column, row: row)
		let horizontalPad: CGFloat = 20.0

		guard let node = item(atRow: row) as? Node else {
			return frame
		}

		// Group headers (`RILLINK`, `SUBSCRIPTIONS`) and top-level smart feeds align cleanly to 20pt left/right rail
		// (10pt outer margin + 10pt inner pill padding, matching the web prototype `.sidebar-scroll` + `.nav-item`).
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

	override func keyDown(with event: NSEvent) {
		if keyboardDelegate?.keydown(event, in: self) ?? false {
			return
		}
		super.keyDown(with: event)
	}
}
