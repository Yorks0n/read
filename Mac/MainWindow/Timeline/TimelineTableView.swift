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
	private lazy var hoverTracker = RillinkTableHoverTracker(tableView: self)

	override func accessibilityLabel() -> String? {
		return NSLocalizedString("Timeline", comment: "Timeline")
	}

	func refreshArticleHover() {
		hoverTracker.refreshHover(animated: true)
	}

	// MARK: - NSResponder

	override func mouseDown(with event: NSEvent) {
		// AppKit does not automatically move firstResponder to an NSTableView when selectionHighlightStyle == .none.
		window?.makeFirstResponderUnlessDescendantIsFirstResponder(self)
		super.mouseDown(with: event)
	}

	override func keyDown(with event: NSEvent) {
		if keyboardDelegate?.keydown(event, in: self) ?? false {
			return
		}
		super.keyDown(with: event)
	}

	// MARK: - NSTableView

	override func reloadData() {
		hoverTracker.clearHover(animated: false)
		super.reloadData()
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func noteNumberOfRowsChanged() {
		super.noteNumberOfRowsChanged()
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func insertRows(at indexes: IndexSet, withAnimation animationOptions: NSTableView.AnimationOptions = []) {
		super.insertRows(at: indexes, withAnimation: animationOptions)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func removeRows(at indexes: IndexSet, withAnimation animationOptions: NSTableView.AnimationOptions = []) {
		super.removeRows(at: indexes, withAnimation: animationOptions)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	override func moveRow(at oldIndex: Int, to newIndex: Int) {
		super.moveRow(at: oldIndex, to: newIndex)
		hoverTracker.scheduleRefreshAfterLayout()
	}

	// MARK: - NSView

	override var isOpaque: Bool {
		return true
	}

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
		rowHeightDelegate?.timelineTableViewDidLayout(self)
		hoverTracker.didLayout()
	}

	override func viewDidEndLiveResize() {
		super.viewDidEndLiveResize()
		rowHeightDelegate?.timelineTableViewDidEndLiveResize(self)
	}
}
