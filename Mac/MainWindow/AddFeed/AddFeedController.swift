//
//  AddFeedController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 8/28/16.
//  Copyright © 2016 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import RSCore
import RSTree
import Account

@MainActor final class AddFeedController: AddFeedWindowControllerDelegate {
	private let hostWindow: NSWindow
	private let selectAddedFeed: Bool
	private var addFeedWindowController: AddFeedWindowController?

	init(hostWindow: NSWindow, selectAddedFeed: Bool = true) {
		self.hostWindow = hostWindow
		self.selectAddedFeed = selectAddedFeed
	}

	func showAddFeedSheet(_ urlString: String? = nil, _ name: String? = nil, _ account: Account? = nil, _ folder: Folder? = nil) {
		guard addFeedWindowController == nil else {
			return
		}
		let folderTreeControllerDelegate = FolderTreeControllerDelegate()
		let folderTreeController = TreeController(delegate: folderTreeControllerDelegate)

		let windowController = AddFeedWindowController(urlString: urlString ?? urlStringFromPasteboard,
													   name: name,
													   account: account,
													   folder: folder,
													   folderTreeController: folderTreeController,
													   delegate: self)
		addFeedWindowController = windowController
		windowController.runSheetOnWindow(hostWindow)
	}

	// MARK: - AddFeedWindowControllerDelegate

	func addFeedWindowController(_ controller: AddFeedWindowController, userEnteredURL url: URL, userEnteredTitle title: String?, container: Container) {
		guard addFeedWindowController === controller, !controller.isFindingFeed else {
			return
		}
		guard let account = container.account else {
			closeAddFeedSheet(.cancel)
			return
		}

		if let existingFeed = account.existingFeed(withURL: url.absoluteString) {
			closeAddFeedSheet(.OK)
			showAlreadySubscribedError(existingFeed, account: account)
			return
		}

		controller.showFindingFeed(url: url)
		account.createFeed(url: url.absoluteString, name: title, container: container, validateFeed: true) { result in
			self.closeAddFeedSheet(.OK)
			switch result {
			case .success(let feed):
				if self.selectAddedFeed {
					NotificationCenter.default.post(name: .UserDidAddFeed, object: self, userInfo: [UserInfoKey.feed: feed])
				}
			case .failure(let error):
				switch error {
				case AccountError.createErrorAlreadySubscribed:
					self.showAlreadySubscribedError(account.existingFeed(withURL: url.absoluteString), account: account)
				case AccountError.createErrorNotFound:
					self.showNoFeedsErrorMessage()
				default:
					DispatchQueue.main.async {
						NSApplication.shared.presentError(error)
					}
				}
			}
		}
	}

	func addFeedWindowControllerUserDidCancel(_ controller: AddFeedWindowController) {
		if addFeedWindowController === controller && !controller.isFindingFeed {
			closeAddFeedSheet(.cancel)
		}
	}
}

private extension AddFeedController {
	var urlStringFromPasteboard: String? {
		if let urlString = NSPasteboard.urlString(from: NSPasteboard.general) {
			return urlString.normalizedURL
		}
		return nil
	}

	func closeAddFeedSheet(_ returnCode: NSApplication.ModalResponse) {
		if let sheetWindow = addFeedWindowController?.window, sheetWindow.sheetParent === hostWindow {
			hostWindow.endSheet(sheetWindow, returnCode: returnCode)
		}
		addFeedWindowController = nil
	}

	// MARK: - Errors

	func showAlreadySubscribedError(_ feed: Feed?, account: Account) {
		let alert = NSAlert()
		alert.alertStyle = .informational
		alert.messageText = NSLocalizedString("Already added", comment: "Feed finder")
		alert.informativeText = alreadySubscribedErrorText(feed, account: account)
		alert.beginSheetModal(for: hostWindow)
	}

	func alreadySubscribedErrorText(_ feed: Feed?, account: Account) -> String {
		let genericText = NSLocalizedString("Can’t add this feed because you’ve already added it.", comment: "Feed finder")

		guard let feed else {
			return genericText
		}

		let folderNames = account.existingContainers(withFeed: feed)
			.compactMap { ($0 as? Folder)?.nameForDisplay }
			.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
		if folderNames.isEmpty {
			return genericText
		}

		let quotedNames = folderNames.map { "“\($0)”" }
		let formatString = NSLocalizedString("Can’t add this feed because you’ve already added it in %@.", comment: "Feed finder")
		return NSString.localizedStringWithFormat(formatString as NSString, quotedNames.formatted(.list(type: .and))) as String
	}

	func showInitialDownloadError(_ error: Error) {
		let alert = NSAlert()
		alert.alertStyle = .informational
		alert.messageText = NSLocalizedString("Download Error", comment: "Feed finder")

		let formatString = NSLocalizedString("Can’t add this feed because of a download error: “%@”", comment: "Feed finder")
		let errorText = NSString.localizedStringWithFormat(formatString as NSString, error.localizedDescription)
		alert.informativeText = errorText as String
		alert.beginSheetModal(for: hostWindow)
	}

	func showNoFeedsErrorMessage() {
		let alert = NSAlert()
		alert.alertStyle = .informational
		alert.messageText = NSLocalizedString("Unable to Add Feed", comment: "Feed finder")
		alert.informativeText = NSLocalizedString("Can’t add a feed because no feed was found.", comment: "Feed finder")
		alert.beginSheetModal(for: hostWindow)
	}
}
