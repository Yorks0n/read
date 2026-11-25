//
//  AccountsDetailViewController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 3/20/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import AppKit
import SwiftUI
import Account
import RSCore

final class AccountsDetailViewController: NSViewController {

	let account: Account
	private var accountsWindowController: NSWindowController?
	private var inoreaderSetupSheetWindow: NSWindow?

	init(account: Account) {
		self.account = account
		super.init(nibName: nil, bundle: nil)
	}

	public required init?(coder: NSCoder) {
		fatalError("AccountsDetailViewController does not support init(coder:)")
	}

	override func loadView() {
		let detailView = AccountsDetailView(account: account) { [weak self] in
			self?.showCredentials()
		}
		let hostingView = NSHostingView(rootView: detailView)
		hostingView.sizingOptions = []
		self.view = hostingView
	}

	private func showCredentials() {
		guard let window = view.window else {
			return
		}

		switch account.type {
		case .feedbin:
			let accountsFeedbinWindowController = AccountsFeedbinWindowController()
			accountsWindowController = accountsFeedbinWindowController
			accountsFeedbinWindowController.account = account
			accountsFeedbinWindowController.runSheetOnWindow(window)

		case .inoreader:
			if InoreaderOAuthConfiguration.hasBuiltInCredentials {
				startInoreaderReauthorization(in: window)
			} else {
				presentInoreaderOAuthSetupSheet(in: window)
			}

		case .bazQux, .theOldReader, .freshRSS:
			let accountsReaderAPIWindowController = AccountsReaderAPIWindowController()
			accountsWindowController = accountsReaderAPIWindowController
			accountsReaderAPIWindowController.accountType = account.type
			accountsReaderAPIWindowController.account = account
			accountsReaderAPIWindowController.runSheetOnWindow(window)

		case .newsBlur:
			let accountsNewsBlurWindowController = AccountsNewsBlurWindowController()
			accountsWindowController = accountsNewsBlurWindowController
			accountsNewsBlurWindowController.account = account
			accountsNewsBlurWindowController.runSheetOnWindow(window)

		default:
			break
		}
	}

	private func presentInoreaderOAuthSetupSheet(in window: NSWindow) {
		let setupView = InoreaderOAuthSetupView(
			isReauthorizing: true,
			onCancel: { [weak self, weak window] in
				if let window, let sheet = self?.inoreaderSetupSheetWindow {
					window.endSheet(sheet, returnCode: .cancel)
				}
			},
			onAuthorize: { [weak self, weak window] in
				if let window, let sheet = self?.inoreaderSetupSheetWindow {
					window.endSheet(sheet, returnCode: .OK)
				}
			}
		)
		let hostingController = NSHostingController(rootView: setupView)
		let panel = NSWindow(contentViewController: hostingController)
		panel.styleMask = [.titled, .closable]
		panel.title = NSLocalizedString("Inoreader OAuth 2.0", comment: "Inoreader OAuth sheet title")
		inoreaderSetupSheetWindow = panel

		window.beginSheet(panel) { [weak self] response in
			self?.inoreaderSetupSheetWindow = nil
			if response == .OK {
				self?.startInoreaderReauthorization(in: window)
			}
		}
	}

	private func startInoreaderReauthorization(in window: NSWindow) {
		let operation = OAuthAccountAuthorizationOperation(accountType: .inoreader)
		operation.existingAccount = account
		operation.delegate = self
		operation.presentationAnchor = window

		let alert = NSAlert()
		alert.alertStyle = .informational
		alert.messageText = NSLocalizedString("Waiting for access to Inoreader", comment: "Alert title when re-authorizing Inoreader")
		alert.informativeText = NSLocalizedString("A web browser will open the Inoreader login for you to authorize access.", comment: "Alert info when re-authorizing Inoreader")
		alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel button"))

		alert.beginSheetModal(for: window) { response in
			if response == .alertFirstButtonReturn {
				operation.cancel()
			}
		}

		operation.completionBlock = { _ in
			guard alert.window.isVisible else {
				return
			}
			window.endSheet(alert.window)
		}

		MainThreadOperationQueue.shared.add(operation)
	}
}

extension AccountsDetailViewController: OAuthAccountAuthorizationOperationDelegate {

	func oauthAccountAuthorizationOperation(_ operation: OAuthAccountAuthorizationOperation, didCreate account: Account) {
		NSApp.activate(ignoringOtherApps: true)
		account.triggerRefreshAll()
	}

	func oauthAccountAuthorizationOperation(_ operation: OAuthAccountAuthorizationOperation, didFailWith error: Error) {
		NSApp.activate(ignoringOtherApps: true)
		view.window?.presentError(error)
	}
}
