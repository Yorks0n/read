//
//  AccountsAddCloudKitWindowController.swift
//  NetNewsWire
//
//  Created by Maurice Parker on 3/18/20.
//  Copyright © 2020 Ranchero Software. All rights reserved.
//

import Foundation
import Account

final class AccountsAddCloudKitWindowController: NSWindowController {
	private weak var hostWindow: NSWindow?

	convenience init() {
		self.init(windowNibName: "AccountsAddCloudKit")
	}

	// MARK: - API

	func runSheetOnWindow(_ hostWindow: NSWindow) async -> NSApplication.ModalResponse? {
		assert(window != nil)
		guard let window else {
			return nil
		}

		self.hostWindow = hostWindow
		return await hostWindow.beginSheet(window)
	}

	// MARK: - Actions

	@IBAction func cancel(_ sender: Any) {
		assert(hostWindow != nil && window != nil)
		guard let hostWindow, let window else {
			return
		}

		hostWindow.endSheet(window, returnCode: NSApplication.ModalResponse.cancel)
	}

	@IBAction func create(_ sender: Any) {
		assert(!AccountManager.shared.hasiCloudAccount)

		Task { @MainActor [weak self] in
			guard let self else {
				return
			}
			guard await AddCloudKitAccountUtilities.isCloudKitAccountAvailable() else {
				self.presentError(AddCloudKitAccountError.iCloudDriveMissing)
				return
			}

			assert(self.hostWindow != nil && self.window != nil)
			guard let hostWindow = self.hostWindow, let window = self.window else {
				return
			}

			_ = AddCloudKitAccountUtilities.activateDefaultiCloudAccount(deactivateEmptyLocalAccount: false)
			hostWindow.endSheet(window, returnCode: NSApplication.ModalResponse.OK)
		}
	}
}
