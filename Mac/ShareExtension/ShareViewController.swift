//
//  ShareViewController.swift
//  ShareExtension
//
//  Created by Maurice Parker on 8/13/20.
//  Copyright © 2020 Ranchero Software. All rights reserved.
//

import AppKit
import UniformTypeIdentifiers
import Synchronization

final class ShareViewController: NSViewController {
	@IBOutlet var nameTextField: NSTextField!
	@IBOutlet var folderPopUpButton: NSPopUpButton!

	private static let readLaterSentinel = "nnw-read-later-sentinel"

	private struct State: Sendable {
		var url: URL?
	}
	private let state = Mutex(State())

	nonisolated private var url: URL? {
		get {
			state.withLock { $0.url }
		}
		set {
			state.withLock { $0.url = newValue }
		}
	}
	private var extensionContainers: ExtensionContainers?

	override var nibName: NSNib.Name? {
		return NSNib.Name("ShareViewController")
	}

	override func loadView() {
		super.loadView()

		extensionContainers = ExtensionContainersFile.read()
		buildFolderPopupMenu()

		var provider: NSItemProvider?

		// Try to get any HTML/URL metadata passed from Safari
		for item in self.extensionContext!.inputItems as! [NSExtensionItem] {
			for itemProvider in item.attachments! {
				if itemProvider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
					provider = itemProvider
				}
			}
		}

		if let provider {
			provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil, completionHandler: { [weak self] (pList, error) in
				if error != nil {
					return
				}
				guard let dataGraph = pList as? NSDictionary,
					  let results = dataGraph["NSExtensionJavaScriptPreprocessingResultsKey"] as? NSDictionary else {
					return
				}
				if let urlString = results["url"] as? String, let url = URL(string: urlString) {
					self?.url = url
				}
				if let title = results["title"] as? String, !title.isEmpty {
					DispatchQueue.main.async {
						if self?.nameTextField.stringValue.isEmpty == true {
							self?.nameTextField.stringValue = title
						}
					}
				}
			})
			return
		}

		// Try to get the URL if it is passed in as a URL
		for item in self.extensionContext!.inputItems as! [NSExtensionItem] {
			for itemProvider in item.attachments! {
				if itemProvider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
					provider = itemProvider
				}
			}
		}

		if let provider {
			provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil, completionHandler: { [weak self] (urlCoded, error) in
				if error != nil {
					return
				}
				if let url = urlCoded as? URL {
					self?.url = url
					return
				}
				if let urlData = urlCoded as? Data {
					self?.url = URL(dataRepresentation: urlData, relativeTo: nil)
				}
			})
		}
	}

	@IBAction func send(_ sender: AnyObject?) {
		guard let url else {
			self.extensionContext!.completeRequest(returningItems: [], completionHandler: nil)
			return
		}

		let name = nameTextField.stringValue.isEmpty ? nil : nameTextField.stringValue

		if isReadLaterSelected() {
			let preferredAccount = extensionContainers?.accounts.first(where: { $0.type == .cloudKit })
				?? extensionContainers?.accounts.first(where: { $0.name == "iCloud" })
				?? extensionContainers?.accounts.first
			if let containerID = preferredAccount?.containerID {
				let request = ExtensionFeedAddRequest(
					name: name,
					feedURL: url,
					destinationContainerID: containerID,
					kind: .saveReadLater
				)
				ExtensionFeedAddRequestFile.save(request)
			}
			self.extensionContext!.completeRequest(returningItems: [], completionHandler: nil)
			return
		}

		guard let selectedContainer = selectedContainer(), let containerID = selectedContainer.containerID else {
			self.extensionContext!.completeRequest(returningItems: [], completionHandler: nil)
			return
		}

		let request = ExtensionFeedAddRequest(name: name, feedURL: url, destinationContainerID: containerID, kind: .addFeed)
		ExtensionFeedAddRequestFile.save(request)

		self.extensionContext!.completeRequest(returningItems: [], completionHandler: nil)
	}

	@IBAction func cancel(_ sender: AnyObject?) {
		let cancelError = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil)
		self.extensionContext!.cancelRequest(withError: cancelError)
	}
}

private extension ShareViewController {

	func buildFolderPopupMenu() {
		let menu = NSMenu(title: "Destination")
		menu.autoenablesItems = false

		guard let extensionContainers else {
			folderPopUpButton.menu = nil
			return
		}

		let readLaterItem = NSMenuItem(
			title: NSLocalizedString("Read Later (Save Offline Article)", comment: "Mac Share Extension Read Later item"),
			action: nil,
			keyEquivalent: ""
		)
		readLaterItem.representedObject = Self.readLaterSentinel
		menu.addItem(readLaterItem)
		menu.addItem(.separator())

		let defaultMenuItem: NSMenuItem? = readLaterItem

		for account in extensionContainers.accounts {
			let menuItem = NSMenuItem(title: account.name, action: nil, keyEquivalent: "")
			menuItem.representedObject = account

			if account.disallowFeedInRootFolder {
				menuItem.isEnabled = false
			}

			menu.addItem(menuItem)

			for folder in account.folders {
				let menuItem = NSMenuItem(title: folder.name, action: nil, keyEquivalent: "")
				menuItem.indentationLevel = 1
				menuItem.representedObject = folder
				menu.addItem(menuItem)
			}
		}

		folderPopUpButton.menu = menu
		folderPopUpButton.select(defaultMenuItem)
	}

	func isReadLaterSelected() -> Bool {
		(folderPopUpButton.selectedItem?.representedObject as? String) == Self.readLaterSentinel
	}

	func selectedContainer() -> ExtensionContainer? {
		folderPopUpButton.selectedItem?.representedObject as? ExtensionContainer
	}
}
