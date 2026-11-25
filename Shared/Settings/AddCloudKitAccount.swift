//
//  AddCloudKitAccount.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 9/22/25.
//  Copyright © 2025 Ranchero Software. All rights reserved.
//

import Foundation
#if canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#endif
import RSCore
import Account

enum AddCloudKitAccountError: LocalizedError, RecoverableError, Sendable {
	case iCloudDriveMissing

	var errorDescription: String? {
		NSLocalizedString("Can’t Add iCloud Account", comment: "CloudKit account setup failure description — iCloud Drive not enabled.")
	}

	var recoverySuggestion: String? {
		#if os(macOS)
		NSLocalizedString("Open System Settings to configure iCloud and enable iCloud Drive.", comment: "CloudKit account setup recovery suggestion")
		#else
		NSLocalizedString("Open Settings to configure iCloud and enable iCloud Drive.", comment: "CloudKit account setup recovery suggestion")
		#endif
	}

	var recoveryOptions: [String] {
		#if os(macOS)
		[NSLocalizedString("Open System Settings", comment: "Open System Settings button"), NSLocalizedString("Cancel", comment: "Cancel button")]
		#else
		[NSLocalizedString("Open Settings", comment: "Open Settings button"), NSLocalizedString("Cancel", comment: "Cancel button")]
		#endif
	}

	func attemptRecovery(optionIndex recoveryOptionIndex: Int) -> Bool {
		guard recoveryOptionIndex == 0 else {
			return false
		}

		Task { @MainActor in
			AddCloudKitAccountUtilities.openiCloudSettings()
		}

		return true
	}
}

struct AddCloudKitAccountUtilities {
	static var isiCloudDriveEnabled: Bool {
		Platform.deviceHasiCloudAccount
	}

	static func isCloudKitAccountAvailable() async -> Bool {
		if Platform.deviceHasiCloudAccount {
			return true
		}
		return await AccountManager.isCloudKitAvailable()
	}

	/// On first install, automatically enables the iCloud account when the device is signed into iCloud,
	/// triggers syncing of any existing iCloud subscriptions/settings (or initializes iCloud storage when empty),
	/// and deactivates the empty local account so feeds naturally live in iCloud.
	@MainActor static func enableiCloudOnFirstRunIfAvailable() {
		guard !Platform.isRunningUnitTests else {
			return
		}

		NSUbiquitousKeyValueStore.default.synchronize()

		guard !AccountManager.shared.hasiCloudAccount else {
			return
		}

		if Platform.deviceHasiCloudAccount {
			activateDefaultiCloudAccount(deactivateEmptyLocalAccount: true)
			return
		}

		Task { @MainActor in
			let isAvailable = await AccountManager.isCloudKitAvailable()
			guard isAvailable, !AccountManager.shared.hasiCloudAccount else {
				return
			}
			activateDefaultiCloudAccount(deactivateEmptyLocalAccount: true)
		}
	}

	@MainActor @discardableResult
	static func activateDefaultiCloudAccount(deactivateEmptyLocalAccount: Bool) -> Account {
		let iCloudAccount = AccountManager.shared.createAccount(type: .cloudKit)
		if AppDefaults.addFeedAccountID == nil {
			AppDefaults.addFeedAccountID = iCloudAccount.accountID
		}
		if AppDefaults.addFolderAccountID == nil {
			AppDefaults.addFolderAccountID = iCloudAccount.accountID
		}
		if deactivateEmptyLocalAccount {
			let localAccount = AccountManager.shared.defaultAccount
			if !localAccount.hasAtLeastOneFeed() && (localAccount.folders?.isEmpty ?? true) {
				localAccount.isActive = false
			}
		}
		return iCloudAccount
	}

	@MainActor static func openiCloudSettings() {
#if os(macOS)
		if let url = URL(string: "x-apple.systempreferences:com.apple.preferences.AppleIDPrefPane") {
			NSWorkspace.shared.open(url)
		}
#else
		if let url = URL(string: "App-prefs:APPLE_ACCOUNT") {
			UIApplication.shared.open(url)
		}
#endif
	}
}
