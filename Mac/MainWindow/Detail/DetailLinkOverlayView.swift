//
//  DetailLinkOverlayView.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 12/16/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import AppKit
import Articles

final class DetailLinkOverlayView: NSView {

	@IBOutlet var urlLabel: NSTextField!

	var mouseoverLink: String? {
		didSet {
			updateLinkForDisplay()
		}
	}

	private var linkForDisplay: String? {
		didSet {
			guard linkForDisplay != oldValue else {
				return
			}
			scheduleVisibilityUpdate()
		}
	}

	private var didConfigureLayerRadius = false
	private var pendingVisibilityWorkItem: DispatchWorkItem?
	private var isCurrentlyVisible = false

	override var isOpaque: Bool {
		return false
	}

	nonisolated override var isFlipped: Bool {
		return true
	}

	override var wantsUpdateLayer: Bool {
		return true
	}

	override func awakeFromNib() {
		MainActor.assumeIsolated {
			super.awakeFromNib()
			wantsLayer = true
			alphaValue = 0.0
			isHidden = true
		}
	}

	override func updateLayer() {
		guard let layer = layer else {
			return
		}
		if !didConfigureLayerRadius {
			layer.cornerRadius = 5.0
			didConfigureLayerRadius = true
		}

		let color = self.effectiveAppearance.isDarkMode ? NSColor.textBackgroundColor : NSColor(named: "DetailLinkOverlayBackground")!
		layer.backgroundColor = color.cgColor
	}
}

// MARK: - Private

private extension DetailLinkOverlayView {

	func updateLinkForDisplay() {
		if let mouseoverLink = mouseoverLink, !mouseoverLink.isEmpty {
			linkForDisplay = mouseoverLink.strippingHTTPOrHTTPSScheme
		} else {
			linkForDisplay = nil
		}
	}

	func scheduleVisibilityUpdate() {
		pendingVisibilityWorkItem?.cancel()
		pendingVisibilityWorkItem = nil

		if let link = linkForDisplay {
			urlLabel.stringValue = link
			needsLayout = true

			// Already visible: update URL immediately without blinking.
			if isCurrentlyVisible {
				return
			}

			let workItem = DispatchWorkItem { [weak self] in
				guard let self, self.linkForDisplay != nil else {
					return
				}
				self.isCurrentlyVisible = true
				self.isHidden = false
				Motion.animate(duration: Motion.micro) {
					self.animator().alphaValue = 1.0
				}
			}
			pendingVisibilityWorkItem = workItem
			DispatchQueue.main.asyncAfter(deadline: .now() + Motion.hoverDebounce, execute: workItem)
		} else {
			guard isCurrentlyVisible || !isHidden else {
				return
			}

			let workItem = DispatchWorkItem { [weak self] in
				guard let self, self.linkForDisplay == nil else {
					return
				}
				self.isCurrentlyVisible = false
				Motion.animate(duration: Motion.micro, animations: {
					self.animator().alphaValue = 0.0
				}, completion: { [weak self] in
					guard let self, !self.isCurrentlyVisible else {
						return
					}
					self.urlLabel.stringValue = ""
					self.isHidden = true
				})
			}
			pendingVisibilityWorkItem = workItem
			DispatchQueue.main.asyncAfter(deadline: .now() + Motion.hoverDebounce, execute: workItem)
		}
	}
}
