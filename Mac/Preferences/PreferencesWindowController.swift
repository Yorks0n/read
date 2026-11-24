//
//  PreferencesWindowController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 8/1/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import SwiftUI

private struct PreferencesToolbarItemSpec {

	let identifier: NSToolbarItem.Identifier
	let name: String
	let image: NSImage?
	let preferredHeight: CGFloat?
	let makeViewController: @MainActor () -> NSViewController
}

private final class PreferencesHostingViewController<Content: View>: NSHostingController<Content> {

	private let initialContentSize: NSSize

	init(rootView: Content, preferredSize: NSSize) {
		self.initialContentSize = preferredSize
		super.init(rootView: rootView)
		self.sizingOptions = []
		self.preferredContentSize = preferredSize
	}

	@MainActor @preconcurrency required dynamic init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.frame = NSRect(origin: .zero, size: initialContentSize)
	}
}

final class PreferencesWindowController: NSWindowController, NSToolbarDelegate {

	private static let minimumWindowWidth = CGFloat(740.0) // Wide enough to display all 7 toolbar tabs without overflow
	private static let defaultSwiftUIPaneHeight = CGFloat(560.0)
	private var viewControllers = [NSToolbarItem.Identifier: NSViewController]()
	private var preferredHeights = [NSToolbarItem.Identifier: CGFloat]()
	private let toolbarItemSpecs = [
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("General"),
								   name: NSLocalizedString("General", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarGeneral,
								   preferredHeight: nil,
								   makeViewController: { GeneralPreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Appearance"),
								   name: NSLocalizedString("Appearance", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarAppearance,
								   preferredHeight: nil,
								   makeViewController: { AppearancePreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Timeline"),
								   name: NSLocalizedString("Timeline", comment: "Timeline"),
								   image: Assets.Images.preferencesToolbarTimeline,
								   preferredHeight: nil,
								   makeViewController: { TimelinePreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Accounts"),
								   name: NSLocalizedString("Accounts", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarAccounts,
								   preferredHeight: 480.0,
								   makeViewController: { AccountsPreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Newsletters"),
								   name: NSLocalizedString("Read Later & Mail", comment: "Preferences"),
								   image: NSImage(systemSymbolName: "envelope.badge", accessibilityDescription: "Read Later & Mail"),
								   preferredHeight: 560.0,
								   makeViewController: {
									   PreferencesHostingViewController(
										   rootView: IMAPNewsletterSettingsView(),
										   preferredSize: NSSize(width: PreferencesWindowController.minimumWindowWidth, height: 560.0)
									   )
								   }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Storage"),
								   name: NSLocalizedString("Storage & Cache", comment: "Preferences"),
								   image: NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Storage & Cache"),
								   preferredHeight: 560.0,
								   makeViewController: {
									   PreferencesHostingViewController(
										   rootView: StorageAndCacheSettingsView(),
										   preferredSize: NSSize(width: PreferencesWindowController.minimumWindowWidth, height: 560.0)
									   )
								   }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Advanced"),
								   name: NSLocalizedString("Advanced", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarAdvanced,
								   preferredHeight: nil,
								   makeViewController: { AdvancedPreferencesViewController() })
	]

	convenience init() {
		self.init(windowNibName: "PreferencesWindow")
	}

	override func windowDidLoad() {
		guard let window, let firstToolbarItemSpec = toolbarItemSpecs.first else {
			return
		}

		let toolbar = NSToolbar(identifier: NSToolbar.Identifier("PreferencesToolbar"))
		toolbar.delegate = self
		toolbar.autosavesConfiguration = false
		toolbar.allowsUserCustomization = false
		toolbar.displayMode = .iconAndLabel
		toolbar.selectedItemIdentifier = firstToolbarItemSpec.identifier

		window.showsToolbarButton = false
		window.styleMask.insert(.resizable)
		window.minSize = NSSize(width: Self.minimumWindowWidth, height: 240.0)
		window.contentMinSize = NSSize(width: Self.minimumWindowWidth, height: 220.0)
		window.toolbar = toolbar

		switchToView(for: firstToolbarItemSpec)

		window.center()
	}

	// MARK: Actions

	@objc func toolbarItemClicked(_ sender: Any?) {
		guard let toolbarItem = sender as? NSToolbarItem, let toolbarItemSpec = toolbarItemSpec(for: toolbarItem.itemIdentifier) else {
			return
		}
		switchToView(for: toolbarItemSpec)
	}

	// MARK: NSToolbarDelegate

	func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
		guard let toolbarItemSpec = toolbarItemSpec(for: itemIdentifier) else {
			return nil
		}

		let toolbarItem = NSToolbarItem(itemIdentifier: toolbarItemSpec.identifier)
		toolbarItem.action = #selector(toolbarItemClicked(_:))
		toolbarItem.target = self
		toolbarItem.label = toolbarItemSpec.name
		toolbarItem.paletteLabel = toolbarItem.label
		toolbarItem.image = toolbarItemSpec.image

		return toolbarItem
	}

	func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		toolbarItemSpecs.map { $0.identifier }
	}

	func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		toolbarDefaultItemIdentifiers(toolbar)
	}

	func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
		toolbarDefaultItemIdentifiers(toolbar)
	}
}

private extension PreferencesWindowController {

	var currentView: NSView? {
		window?.contentView?.subviews.first
	}

	func toolbarItemSpec(for identifier: NSToolbarItem.Identifier) -> PreferencesToolbarItemSpec? {
		toolbarItemSpecs.first { $0.identifier == identifier }
	}

	func switchToView(for toolbarItemSpec: PreferencesToolbarItemSpec) {
		guard let window, let contentView = window.contentView else {
			return
		}

		let newViewController = viewController(for: toolbarItemSpec)
		let newView = newViewController.view
		if newView == currentView {
			return
		}

		newView.nextResponder = newViewController
		newViewController.nextResponder = contentView

		window.title = toolbarItemSpec.name

		let targetHeight = resolvedPreferredHeight(for: toolbarItemSpec, view: newView)

		if let currentView {
			currentView.removeFromSuperview()
		}

		resizeWindow(toFitView: newView, targetHeight: targetHeight)

		newView.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(newView)
		var constraints = [
			newView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			newView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			newView.topAnchor.constraint(equalTo: contentView.topAnchor)
		]
		if toolbarItemSpec.preferredHeight != nil {
			constraints.append(newView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor))
		} else {
			let bottomConstraint = newView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor)
			bottomConstraint.priority = .defaultHigh
			constraints.append(bottomConstraint)
		}
		NSLayoutConstraint.activate(constraints)

		window.makeFirstResponder(newView)
	}

	func viewController(for toolbarItemSpec: PreferencesToolbarItemSpec) -> NSViewController {
		if let cachedViewController = viewControllers[toolbarItemSpec.identifier] {
			return cachedViewController
		}

		let viewController = toolbarItemSpec.makeViewController()
		viewControllers[toolbarItemSpec.identifier] = viewController
		return viewController
	}

	func resolvedPreferredHeight(for spec: PreferencesToolbarItemSpec, view: NSView) -> CGFloat {
		if let explicitHeight = spec.preferredHeight {
			return explicitHeight
		}
		if let cached = preferredHeights[spec.identifier], cached > 0 {
			return cached
		}
		var height = view.frame.height
		if height <= 1.0 {
			height = view.fittingSize.height
		}
		if height <= 1.0 {
			height = Self.defaultSwiftUIPaneHeight
		}
		preferredHeights[spec.identifier] = height
		return height
	}

	func resizeWindow(toFitView view: NSView, targetHeight: CGFloat) {
		guard let window else {
			return
		}

		let currentWindowFrame = window.frame
		let currentContentRect = window.contentRect(forFrameRect: currentWindowFrame)
		let chromeHeight = currentWindowFrame.height - currentContentRect.height

		let visibleScreenFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
		let maxContentHeight = visibleScreenFrame.map { max(320.0, $0.height - chromeHeight - 40.0) } ?? targetHeight
		let clampedContentHeight = min(targetHeight, maxContentHeight)

		let contentWidth = max(Self.minimumWindowWidth, currentContentRect.width)
		let desiredContentRect = NSRect(origin: currentContentRect.origin, size: NSSize(width: contentWidth, height: clampedContentHeight))
		var updatedWindowFrame = window.frameRect(forContentRect: desiredContentRect)
		updatedWindowFrame.origin.x = currentWindowFrame.origin.x
		updatedWindowFrame.origin.y = currentWindowFrame.maxY - updatedWindowFrame.height

		if let visibleScreenFrame {
			updatedWindowFrame.origin.y = max(visibleScreenFrame.minY + 16.0, min(updatedWindowFrame.origin.y, visibleScreenFrame.maxY - updatedWindowFrame.height))
		}

		if currentWindowFrame != updatedWindowFrame {
			window.setFrame(updatedWindowFrame, display: true, animate: true)
		}
	}
}
