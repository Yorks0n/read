//
//  AddFeedWindowController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 8/1/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import RSCore
import RSTree
import Articles
import Account

@MainActor protocol AddFeedWindowControllerDelegate: AnyObject {
	// userEnteredURL will have already been validated and normalized.
	func addFeedWindowController(_: AddFeedWindowController, userEnteredURL: URL, userEnteredTitle: String?, container: Container)
	func addFeedWindowControllerUserDidCancel(_: AddFeedWindowController)
}

final class AddFeedWindowController: NSWindowController {
    @IBOutlet var urlTextField: NSTextField!
	@IBOutlet var nameTextField: NSTextField!
	@IBOutlet var addButton: NSButton!
	@IBOutlet var folderPopupButton: NSPopUpButton!

	private var urlString: String?
	private var initialName: String?
	private weak var initialAccount: Account?
	private var initialFolder: Folder?
	private weak var delegate: AddFeedWindowControllerDelegate?
	private var folderTreeController: TreeController!
	private(set) var isFindingFeed = false

	private var userEnteredTitle: String? {
		var s = nameTextField.stringValue
		s = s.collapsingWhitespace
		if s.isEmpty {
			return nil
		}
		return s
	}

    var hostWindow: NSWindow!

	convenience init(urlString: String?, name: String?, account: Account?, folder: Folder?, folderTreeController: TreeController, delegate: AddFeedWindowControllerDelegate?) {
		self.init(windowNibName: NSNib.Name("AddFeedSheet"))
		self.urlString = urlString
		self.initialName = name
		self.initialAccount = account
		self.initialFolder = folder
		self.delegate = delegate
		self.folderTreeController = folderTreeController
	}

	func runSheetOnWindow(_ hostWindow: NSWindow) {
		guard let window else {
			return
		}
		hostWindow.beginSheet(window)
	}

	override func windowDidLoad() {
		super.windowDidLoad()
		styleForm()
		if let urlString = urlString {
			urlTextField.stringValue = urlString
		}
		if let initialName = initialName, !initialName.isEmpty {
			nameTextField.stringValue = initialName
		}

		folderPopupButton.menu = FolderTreeMenu.createFolderPopupMenu(with: folderTreeController.rootNode)

		if let account = initialAccount {
			FolderTreeMenu.select(account: account, folder: initialFolder, in: folderPopupButton)
		} else if let container = AddFeedDefaultContainer.defaultContainer {
			if let folder = container as? Folder, let account = folder.account {
				FolderTreeMenu.select(account: account, folder: folder, in: folderPopupButton)
			} else {
				if let account = container as? Account {
					FolderTreeMenu.select(account: account, folder: nil, in: folderPopupButton)
				}
			}
		}

		updateUI()
	}

	func showFindingFeed(url: URL) {
		guard let window, let existingContent = window.contentView else {
			return
		}
		isFindingFeed = true
		window.makeFirstResponder(nil)

		let indicator = NSProgressIndicator()
		indicator.style = .spinning
		indicator.controlSize = .small
		indicator.isIndeterminate = true
		let badge = makeBadge(containing: indicator)

		let title = NSTextField(labelWithString: NSLocalizedString("Finding feed…", comment: "Feed finder"))
		title.font = DesignTokens.Typography.compactTitle
		title.textColor = DesignTokens.Colors.textPrimary
		let address = NSTextField(labelWithString: url.host(percentEncoded: false) ?? url.absoluteString)
		address.font = DesignTokens.Typography.listMeta
		address.textColor = DesignTokens.Colors.textSecondary
		address.lineBreakMode = .byTruncatingMiddle
		address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		let labels = NSStackView(views: [title, address])
		labels.orientation = .vertical
		labels.alignment = .leading
		labels.spacing = 4

		let row = NSStackView(views: [badge, labels])
		row.translatesAutoresizingMaskIntoConstraints = false
		row.orientation = .horizontal
		row.alignment = .centerY
		row.spacing = 12
		let card = RillinkFloatingCardView(cornerRadius: DesignTokens.Layout.popoverCornerRadius)
		card.translatesAutoresizingMaskIntoConstraints = false
		card.contentContainer.addSubview(row)
		let surface = DynamicSurfaceView(color: DesignTokens.Colors.surfaceCanvas)
		let size = NSSize(width: existingContent.bounds.width, height: 120)
		surface.frame = NSRect(origin: .zero, size: size)
		surface.addSubview(card)
		NSLayoutConstraint.activate([
			card.topAnchor.constraint(equalTo: surface.topAnchor, constant: 20),
			card.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 20),
			card.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -20),
			card.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -20),
			row.leadingAnchor.constraint(equalTo: card.contentContainer.leadingAnchor, constant: 16),
			row.trailingAnchor.constraint(equalTo: card.contentContainer.trailingAnchor, constant: -16),
			row.centerYAnchor.constraint(equalTo: card.contentContainer.centerYAnchor)
		])
		window.contentView = surface
		window.setContentSize(size)
		indicator.startAnimation(nil)
	}

    // MARK: Actions

    @IBAction func cancel(_ sender: Any?) {
		cancelSheet()
    }

    @IBAction func addFeed(_ sender: Any?) {
		let urlString = urlTextField.stringValue
		let normalizedURLString = urlString.normalizedURL

		if normalizedURLString.isEmpty {
			cancelSheet()
			return
		}
		guard let url = URL(string: normalizedURLString) else {
			cancelSheet()
			return
		}

		guard let container = selectedContainer() else { return }
		AddFeedDefaultContainer.saveDefaultContainer(container)

		delegate?.addFeedWindowController(self, userEnteredURL: url, userEnteredTitle: userEnteredTitle, container: container)

    }

	@IBAction func localShowFeedList(_ sender: Any?) {
		NSApplication.shared.sendAction(NSSelectorFromString("showFeedList:"), to: nil, from: sender)
		hostWindow.endSheet(window!, returnCode: NSApplication.ModalResponse.continue)
	}

	// MARK: NSTextFieldDelegate

	@objc func controlTextDidEndEditing(_ obj: Notification) {
		updateUI()
	}

	@objc func controlTextDidChange(_ obj: Notification) {
		updateUI()
	}
}

private extension AddFeedWindowController {

	func styleForm() {
		guard let contentView = window?.contentView else {
			return
		}
		for label in contentView.subviews.compactMap({ $0 as? NSTextField }) where !label.isEditable {
			label.font = DesignTokens.Typography.controlLabel
			label.textColor = DesignTokens.Colors.textSecondary
		}
		for field in [urlTextField, nameTextField].compactMap({ $0 }) {
			field.bezelStyle = .roundedBezel
			field.textColor = DesignTokens.Colors.textPrimary
			field.backgroundColor = DesignTokens.Colors.surfaceListPane
			field.focusRingType = .default
		}
		addButton.bezelColor = DesignTokens.Colors.accentAction
		if #available(macOS 26.0, *) {
			addButton.tintProminence = .primary
		}

		let icon = NSImageView()
		icon.image = NSImage(systemSymbolName: "dot.radiowaves.up.forward", accessibilityDescription: nil)?
			.withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
		icon.contentTintColor = DesignTokens.Colors.accentAction
		let badge = makeBadge(containing: icon)
		let title = NSTextField(labelWithString: NSLocalizedString("Add Subscription", comment: "Add RSS subscription sheet title"))
		title.font = DesignTokens.Typography.compactTitle
		title.textColor = DesignTokens.Colors.textPrimary
		let header = NSStackView(views: [badge, title])
		header.translatesAutoresizingMaskIntoConstraints = false
		header.orientation = .horizontal
		header.alignment = .centerY
		header.spacing = 10
		contentView.addSubview(header)
		NSLayoutConstraint.activate([
			header.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
			header.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
			header.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -20)
		])
	}

	func makeBadge(containing icon: NSView) -> NSView {
		let badge = DynamicSurfaceView(color: DesignTokens.Colors.accentActionSoft)
		badge.translatesAutoresizingMaskIntoConstraints = false
		badge.layer?.cornerRadius = DesignTokens.Layout.selectionCornerRadius
		icon.translatesAutoresizingMaskIntoConstraints = false
		badge.addSubview(icon)
		NSLayoutConstraint.activate([
			badge.widthAnchor.constraint(equalToConstant: 34),
			badge.heightAnchor.constraint(equalToConstant: 34),
			icon.widthAnchor.constraint(equalToConstant: 18),
			icon.heightAnchor.constraint(equalToConstant: 18),
			icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
			icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
		])
		return badge
	}

	private func updateUI() {
		addButton.isEnabled = urlTextField.stringValue.mayBeURL && selectedContainer() != nil
	}

	func cancelSheet() {
		delegate?.addFeedWindowControllerUserDidCancel(self)
	}

	func selectedContainer() -> Container? {
		guard let selectedItem = folderPopupButton.selectedItem, selectedItem.isEnabled else {
			return nil
		}
		return selectedItem.representedObject as? Container
	}
}
