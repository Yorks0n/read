//
//  TimelineTableView.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 10/11/16.
//  Copyright © 2016 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import RSCore

/// Measures row heights for rows about to be shown, so they draw at their measured heights.
@MainActor protocol TimelineTableViewRowHeightDelegate: AnyObject {
	func timelineTableViewDidLayout(_ tableView: TimelineTableView)
	func timelineTableViewDidEndLiveResize(_ tableView: TimelineTableView)
}

final class TimelineTableView: NSTableView {

	weak var keyboardDelegate: KeyboardDelegate?
	weak var rowHeightDelegate: TimelineTableViewRowHeightDelegate?

	override func accessibilityLabel() -> String? {
		return NSLocalizedString("Timeline", comment: "Timeline")
	}

	func refreshArticleHover() {
		guard let window, window.isKeyWindow, !isHiddenOrHasHiddenAncestor else {
			return
		}
		let windowPoint = window.mouseLocationOutsideOfEventStream
		let point = convert(windowPoint, from: nil)
		guard visibleRect.contains(point) else {
			return
		}
		let index = row(at: point)
		guard index >= 0, let rowView = rowView(atRow: index, makeIfNecessary: false) as? TimelineTableRowView else {
			return
		}
		rowView.updateHover(at: windowPoint)
	}

	// MARK: - NSResponder

	override func keyDown(with event: NSEvent) {
		if keyboardDelegate?.keydown(event, in: self) ?? false {
			return
		}
		super.keyDown(with: event)
	}

	// MARK: - NSView

	override var isOpaque: Bool {
		return true
	}

	override func layout() {
		super.layout()
		rowHeightDelegate?.timelineTableViewDidLayout(self)
	}

	override func viewDidEndLiveResize() {
		super.viewDidEndLiveResize()
		rowHeightDelegate?.timelineTableViewDidEndLiveResize(self)
	}
}
