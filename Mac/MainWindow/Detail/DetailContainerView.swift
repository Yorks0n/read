//
//  DetailContainerView.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 2/12/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import AppKit

final class DetailContainerView: NSView {

	@IBOutlet var linkOverlayView: DetailLinkOverlayView!

	var contentViewConstraints: [NSLayoutConstraint]?

	/// Horizontal edges that the reader content (web view, header bar, progress bar) follows.
	/// In column layout the article can sit under macOS 26's floating sidebar, so it follows the
	/// safe area. In the standard three-pane layout the reader is never under the sidebar; there the
	/// safe area only produces stale leading insets while the sidebar/list collapse and expand
	/// (e.g. entering/leaving Focus), which shifted the reader content right — so it's ignored.
	private(set) lazy var horizontalContentGuide: NSLayoutGuide = {
		let guide = NSLayoutGuide()
		addLayoutGuide(guide)
		NSLayoutConstraint.activate([
			guide.topAnchor.constraint(equalTo: topAnchor),
			guide.bottomAnchor.constraint(equalTo: bottomAnchor)
		])
		updateHorizontalGuideConstraints(for: guide)
		return guide
	}()

	private var horizontalGuideConstraints = [NSLayoutConstraint]()

	var ignoresHorizontalSafeArea = false {
		didSet {
			guard ignoresHorizontalSafeArea != oldValue else {
				return
			}
			updateHorizontalGuideConstraints(for: horizontalContentGuide)
		}
	}

	private func updateHorizontalGuideConstraints(for guide: NSLayoutGuide) {
		NSLayoutConstraint.deactivate(horizontalGuideConstraints)
		let leading = ignoresHorizontalSafeArea ? leadingAnchor : safeAreaLayoutGuide.leadingAnchor
		let trailing = ignoresHorizontalSafeArea ? trailingAnchor : safeAreaLayoutGuide.trailingAnchor
		horizontalGuideConstraints = [
			guide.leadingAnchor.constraint(equalTo: leading),
			guide.trailingAnchor.constraint(equalTo: trailing)
		]
		NSLayoutConstraint.activate(horizontalGuideConstraints)
	}

	var contentView: NSView? {
		didSet {
			if contentView == oldValue {
				return
			}

			if let currentConstraints = contentViewConstraints {
				NSLayoutConstraint.deactivate(currentConstraints)
			}
			contentViewConstraints = nil
			oldValue?.removeFromSuperviewWithoutNeedingDisplay()

			if let contentView = contentView {
				contentView.translatesAutoresizingMaskIntoConstraints = false
				addSubview(contentView, positioned: .below, relativeTo: linkOverlayView)
				// Leading and trailing follow the safe area so the article view doesn’t extend under the sidebar
				// in column layout on macOS 26. Top sits cleanly below the 44pt reader top bar.
				let constraints = [
					contentView.topAnchor.constraint(equalTo: topAnchor, constant: 40.0),
					contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
					contentView.leadingAnchor.constraint(equalTo: horizontalContentGuide.leadingAnchor),
					contentView.trailingAnchor.constraint(equalTo: horizontalContentGuide.trailingAnchor)
				]
				NSLayoutConstraint.activate(constraints)
				contentViewConstraints = constraints
			}
		}
	}

	override func draw(_ dirtyRect: NSRect) {
		DesignTokens.Colors.surfaceCanvas.set()
		let r = dirtyRect.intersection(bounds)
		r.fill()
	}
}
