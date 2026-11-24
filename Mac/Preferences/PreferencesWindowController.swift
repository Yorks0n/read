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
	let makeViewController: @MainActor () -> NSViewController
}

private final class PreferencesHostingViewController<Content: View>: NSHostingController<Content> {

	private let initialContentSize: NSSize

	init(rootView: Content, preferredSize: NSSize) {
		self.initialContentSize = preferredSize
		super.init(rootView: rootView)
		self.sizingOptions = []
	}

	@MainActor @preconcurrency required dynamic init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.frame = NSRect(origin: .zero, size: initialContentSize)
		view.autoresizingMask = [.width, .height]
	}
}

final class PreferencesWindowController: NSWindowController, NSToolbarDelegate {

	private static let minimumWindowWidth = CGFloat(740.0) // Wide enough to display all 7 toolbar tabs without overflow
	private static let defaultSwiftUIPaneHeight = CGFloat(600.0)
	private var viewControllers = [NSToolbarItem.Identifier: NSViewController]()
	private var preferredHeights = [NSToolbarItem.Identifier: CGFloat]()
	private let toolbarItemSpecs = [
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("General"),
								   name: NSLocalizedString("General", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarGeneral,
								   makeViewController: { GeneralPreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Appearance"),
								   name: NSLocalizedString("Appearance", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarAppearance,
								   makeViewController: { AppearancePreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Timeline"),
								   name: NSLocalizedString("Timeline", comment: "Timeline"),
								   image: Assets.Images.preferencesToolbarTimeline,
								   makeViewController: { TimelinePreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Accounts"),
								   name: NSLocalizedString("Accounts", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarAccounts,
								   makeViewController: { AccountsPreferencesViewController() }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Newsletters"),
								   name: NSLocalizedString("Read Later & Mail", comment: "Preferences"),
								   image: NSImage(systemSymbolName: "envelope.badge", accessibilityDescription: "Read Later & Mail"),
								   makeViewController: {
									   PreferencesHostingViewController(
										   rootView: IMAPNewsletterSettingsView(),
										   preferredSize: NSSize(width: PreferencesWindowController.minimumWindowWidth, height: 640)
									   )
								   }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Storage"),
								   name: NSLocalizedString("Storage & Cache", comment: "Preferences"),
								   image: NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Storage & Cache"),
								   makeViewController: {
									   PreferencesHostingViewController(
										   rootView: StorageAndCacheSettingsView(),
										   preferredSize: NSSize(width: PreferencesWindowController.minimumWindowWidth, height: 620)
									   )
								   }),
		PreferencesToolbarItemSpec(identifier: NSToolbarItem.Identifier("Advanced"),
								   name: NSLocalizedString("Advanced", comment: "Preferences"),
								   image: Assets.Images.preferencesToolbarAdvanced,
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
		if newViewController.view == currentView {
			return
		}

		newViewController.view.nextResponder = newViewController
		newViewController.nextResponder = contentView

		window.title = toolbarItemSpec.name

		let targetHeight = resolvedPreferredHeight(for: toolbarItemSpec, view: newViewController.view)
		resizeWindow(toFitView: newViewController.view, targetHeight: targetHeight)

		if let currentView {
			contentView.replaceSubview(currentView, with: newViewController.view)
		} else {
			contentView.addSubview(newViewController.view)
		}

		newViewController.view.frame = contentView.bounds
		newViewController.view.autoresizingMask = [.width, .height]

		window.makeFirstResponder(newViewController.view)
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
		guard let window, let contentView = window.contentView else {
			return
		}

		let viewFrame = view.frame
		let windowFrame = window.frame
		let contentViewFrame = contentView.frame
		let chromeHeight = windowFrame.height - contentViewFrame.height

		let visibleScreenFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
		let maxContentHeight = visibleScreenFrame.map { max(320.0, $0.height - chromeHeight - 40.0) } ?? targetHeight
		let clampedContentHeight = min(targetHeight, maxContentHeight)

		let windowWidth = max(Self.minimumWindowWidth, windowFrame.width, viewFrame.width)
		let deltaHeight = contentViewFrame.height - clampedContentHeight
		let heightForWindow = windowFrame.height - deltaHeight
		var windowOriginY = windowFrame.minY + deltaHeight
		if let visibleScreenFrame {
			windowOriginY = max(visibleScreenFrame.minY + 16.0, min(windowOriginY, visibleScreenFrame.maxY - heightForWindow))
		}

		var updatedWindowFrame = windowFrame
		updatedWindowFrame.size.height = heightForWindow
		updatedWindowFrame.origin.y = windowOriginY
		updatedWindowFrame.size.width = windowWidth

		let updatedViewFrame = NSRect(origin: .zero, size: NSSize(width: windowWidth, height: clampedContentHeight))
		if viewFrame != updatedViewFrame {
			view.frame = updatedViewFrame
		}

		if windowFrame != updatedWindowFrame {
			contentView.alphaValue = 0.0
			window.setFrame(updatedWindowFrame, display: true, animate: true)
			contentView.alphaValue = 1.0
		}
	}
}
