//
//  AccountInspectorView.swift
//  NetNewsWire-iOS
//
//  Created by Brent Simmons on 11/14/26.
//  Copyright © 2026 Ranchero Software. All rights reserved.
//

import SwiftUI
import AuthenticationServices
import RSCore
import Account

/// An account’s name, active state, credentials, and removal.
struct AccountInspectorView: View {

	let account: Account
	/// Shown as a sheet with a Done button, rather than pushed onto Settings.
	let isModal: Bool

	@Environment(\.dismiss) private var dismiss
	@State private var name: String
	@State private var isActive: Bool
	@State private var syncContentOfUnreadArticles = AccountManager.shared.syncArticleContentForUnreadArticles
	@State private var cloudKitCleanUpInterval = AccountManager.shared.cloudKitAutoCleanUpInterval
	@State private var isShowingCredentials = false
	@State private var isShowingInoreaderOAuthSetup = false
	@State private var oauthErrorMessage: String?
	@State private var oauthHandler = AccountInspectorOAuthHandler()
	@State private var isShowingRemoveConfirmation = false
	@State private var isShowingLimitationsAndSolutions = false

	init(account: Account, isModal: Bool) {
		self.account = account
		self.isModal = isModal
		self._name = State(initialValue: account.name ?? "")
		self._isActive = State(initialValue: account.isActive)
	}

	var body: some View {
		List {
			Section {
				TextField(account.defaultName, text: $name)
					.textInputAutocapitalization(.words)
				Toggle(String(localized: "Active", comment: "Active"), isOn: $isActive)
			} header: {
				AccountIconHeader(accountType: account.type)
			}
			if showsCredentials {
				Section {
					Button(account.type == .inoreader
						   ? String(localized: "Re-authorize", comment: "Re-authorize OAuth account")
						   : String(localized: "Credentials", comment: "Credentials")) {
						if account.type == .inoreader {
							if InoreaderOAuthConfiguration.hasBuiltInCredentials {
								startInoreaderReauthorization()
							} else {
								isShowingInoreaderOAuthSetup = true
							}
						} else {
							isShowingCredentials = true
						}
					}
				}
			}
			if showsSyncContent {
				Section {
					Toggle(String(localized: "Sync Content of Unread Articles", comment: "Sync Content of Unread Articles"), isOn: $syncContentOfUnreadArticles)
					Picker(NSLocalizedString("iCloud Auto-Cleanup", comment: "iCloud auto cleanup picker in Account Inspector"), selection: $cloudKitCleanUpInterval) {
						ForEach(CloudKitAutoCleanUpInterval.allCases) { interval in
							Text(interval.displayName).tag(interval)
						}
					}
				} footer: {
					Text("Syncing article content increases iCloud storage use, sync time, and battery use.\n\nArticle status and the content of starred articles are always synced.", comment: "Sync content of unread articles footer")
				}
			}
			if showsRemoveAccount {
				Section {
					Button(role: .destructive) {
						isShowingRemoveConfirmation = true
					} label: {
						Text("Remove Account", comment: "Remove Account")
							.frame(maxWidth: .infinity)
					}
				} footer: {
					if account.type == .cloudKit {
						Button(String(localized: "How to Optimize iCloud Syncing", comment: "Help link")) {
							isShowingLimitationsAndSolutions = true
						}
						.font(.subheadline)
						.foregroundStyle(.tint)
						.frame(maxWidth: .infinity)
					}
				}
			}
		}
		.settingsAccentTint()
		.navigationTitle(account.nameForDisplay)
		.toolbar {
			if isModal {
				ToolbarItem(placement: .confirmationAction) {
					doneButton
				}
			}
		}
		.onChange(of: name) {
			saveName()
		}
		.onChange(of: isActive) {
			account.isActive = isActive
		}
		.onChange(of: syncContentOfUnreadArticles) {
			AccountManager.shared.syncArticleContentForUnreadArticles = syncContentOfUnreadArticles
		}
		.onChange(of: cloudKitCleanUpInterval) { _, newValue in
			AccountManager.shared.cloudKitAutoCleanUpInterval = newValue
		}
		.sheet(isPresented: $isShowingCredentials) {
			CredentialsAccountView(accountType: account.type, account: account, didAddAccount: nil)
		}
		.sheet(isPresented: $isShowingInoreaderOAuthSetup) {
			InoreaderOAuthSetupView(
				isReauthorizing: true,
				onCancel: {
					isShowingInoreaderOAuthSetup = false
				},
				onAuthorize: {
					isShowingInoreaderOAuthSetup = false
					Task { @MainActor in
						try? await Task.sleep(for: .milliseconds(350))
						startInoreaderReauthorization()
					}
				}
			)
		}
		.errorAlert(message: $oauthErrorMessage)
		.sheet(isPresented: $isShowingLimitationsAndSolutions) {
			SafariView(url: CloudKitWebDocumentation.limitationsAndSolutionsURL)
		}
		.alert(String(localized: "Remove Account", comment: "Remove Account"), isPresented: $isShowingRemoveConfirmation) {
			Button(String(localized: "Cancel", comment: "Cancel button"), role: .cancel) {
			}
			Button(String(localized: "Remove", comment: "Remove"), role: .destructive) {
				removeAccount()
			}
		} message: {
			Text(removeAccountMessage)
		}
	}
}

// MARK: - Private

private extension AccountInspectorView {

	var isDefaultAccount: Bool {
		account == AccountManager.shared.defaultAccount
	}

	var showsCredentials: Bool {
		!isDefaultAccount && (CredentialsAccountView.accountTypes.contains(account.type) || account.type == .inoreader)
	}

	var showsSyncContent: Bool {
		!isDefaultAccount && account.type == .cloudKit
	}

	var showsRemoveAccount: Bool {
		!isDefaultAccount
	}

	var removeAccountMessage: String {
		switch account.type {
		case .feedly, .inoreader:
			NSLocalizedString("Are you sure you want to remove this account? Rillink will no longer be able to access articles and feeds unless the account is added again.", comment: "Log Out and Remove Account")
		default:
			NSLocalizedString("Are you sure you want to remove this account? This cannot be undone.", comment: "Remove Account")
		}
	}

	@ViewBuilder var doneButton: some View {
		if #available(iOS 26, *) {
			Button(role: .confirm) {
				dismiss()
			}
		} else {
			Button(String(localized: "Done", comment: "Done")) {
				dismiss()
			}
		}
	}

	func saveName() {
		account.name = name.isEmpty ? nil : name
	}

	func removeAccount() {
		AccountManager.shared.deleteAccount(account)
		dismiss()
	}

	func startInoreaderReauthorization() {
		let activeScene = UIApplication.shared.connectedScenes
			.compactMap { $0 as? UIWindowScene }
			.first { $0.activationState == .foregroundActive }
			?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
		guard let presentationAnchor = activeScene?.keyWindow ?? activeScene?.windows.first else {
			return
		}

		oauthHandler.didAuthorize = { authorizedAccount in
			authorizedAccount.triggerRefreshAll()
		}
		oauthHandler.didFail = { error in
			oauthErrorMessage = error.localizedDescription
		}

		let operation = OAuthAccountAuthorizationOperation(accountType: .inoreader)
		operation.existingAccount = account
		operation.delegate = oauthHandler
		operation.presentationAnchor = presentationAnchor
		MainThreadOperationQueue.shared.add(operation)
	}
}

@MainActor private final class AccountInspectorOAuthHandler: OAuthAccountAuthorizationOperationDelegate {

	var didAuthorize: ((Account) -> Void)?
	var didFail: ((Error) -> Void)?

	func oauthAccountAuthorizationOperation(_ operation: OAuthAccountAuthorizationOperation, didCreate account: Account) {
		didAuthorize?(account)
	}

	func oauthAccountAuthorizationOperation(_ operation: OAuthAccountAuthorizationOperation, didFailWith error: Error) {
		didFail?(error)
	}
}
