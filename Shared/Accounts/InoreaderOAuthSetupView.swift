//
//  InoreaderOAuthSetupView.swift
//  NetNewsWire
//

import SwiftUI
import Account

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Cross-platform (macOS + iOS) sheet for configuring Inoreader OAuth 2.0 App ID / App Key
/// and launching web authorization via `ASWebAuthenticationSession`.
struct InoreaderOAuthSetupView: View {

	let isReauthorizing: Bool
	let onCancel: @MainActor () -> Void
	let onAuthorize: @MainActor () -> Void

	@State private var appID: String
	@State private var appKey: String
	@State private var copiedRedirectURI = false
	@State private var errorMessage: String?

	init(isReauthorizing: Bool = false, onCancel: @escaping @MainActor () -> Void, onAuthorize: @escaping @MainActor () -> Void) {
		self.isReauthorizing = isReauthorizing
		self.onCancel = onCancel
		self.onAuthorize = onAuthorize
		_appID = State(initialValue: InoreaderOAuthConfiguration.customAppID)
		_appKey = State(initialValue: InoreaderOAuthConfiguration.customAppKey)
	}

	private var canAuthorize: Bool {
		!appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
		!appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	var body: some View {
		#if os(macOS)
		macOSBody
		#else
		iOSBody
		#endif
	}

	#if os(macOS)
	private var macOSBody: some View {
		VStack(alignment: .leading, spacing: 14) {
			HStack(spacing: 12) {
				AccountType.inoreader.image()
					.resizable()
					.scaledToFit()
					.frame(width: 32, height: 32)
				VStack(alignment: .leading, spacing: 2) {
					Text(isReauthorizing
						 ? NSLocalizedString("Re-authorize Inoreader (OAuth 2.0)", comment: "Inoreader OAuth reauth title")
						 : NSLocalizedString("Sign in to Inoreader (OAuth 2.0)", comment: "Inoreader OAuth title"))
						.font(.headline)
					Text(NSLocalizedString("Opens Inoreader’s web authorization page in your browser.", comment: "Inoreader OAuth subtitle"))
						.font(.subheadline)
						.foregroundStyle(.secondary)
				}
			}

			VStack(alignment: .leading, spacing: 6) {
				Text(NSLocalizedString("Create an app in Inoreader Preferences → Developer with the Redirect URI below, then enter your App ID and App Key:", comment: "Inoreader OAuth instructions"))
					.font(.footnote)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)

				HStack(spacing: 8) {
					Text(InoreaderOAuthConfiguration.defaultRedirectURI)
						.font(.system(.footnote, design: .monospaced))
						.textSelection(.enabled)
						.padding(.horizontal, 8)
						.padding(.vertical, 5)
						.background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))

					Button {
						copyRedirectURI()
					} label: {
						Label(
							copiedRedirectURI
								? NSLocalizedString("Copied", comment: "Copied redirect URI")
								: NSLocalizedString("Copy", comment: "Copy redirect URI"),
							systemImage: copiedRedirectURI ? "checkmark" : "doc.on.doc"
						)
					}
					.controlSize(.small)

					Spacer()

					Link(NSLocalizedString("Developer Portal…", comment: "Open Inoreader Developer Portal"), destination: InoreaderOAuthConfiguration.developerPortalURL)
						.font(.footnote)
				}
			}

			Form {
				TextField(NSLocalizedString("App ID (Client ID)", comment: "Inoreader App ID"), text: $appID)
				SecureField(NSLocalizedString("App Key (Client Secret)", comment: "Inoreader App Key"), text: $appKey)
			}
			.formStyle(.grouped)
			.scrollDisabled(true)

			if let errorMessage {
				Text(errorMessage)
					.font(.footnote)
					.foregroundStyle(.red)
					.fixedSize(horizontal: false, vertical: true)
			}

			HStack {
				Spacer()
				Button(NSLocalizedString("Cancel", comment: "Cancel button")) {
					onCancel()
				}
				.keyboardShortcut(.cancelAction)

				Button(NSLocalizedString("Authorize in Browser…", comment: "Authorize Inoreader button")) {
					saveAndAuthorize()
				}
				.keyboardShortcut(.defaultAction)
				.disabled(!canAuthorize)
			}
		}
		.padding(20)
		.frame(width: 480)
	}
	#else
	private var iOSBody: some View {
		NavigationStack {
			Form {
				Section {
					HStack(spacing: 12) {
						Image(uiImage: Assets.accountImage(.inoreader))
							.resizable()
							.scaledToFit()
							.frame(width: 36, height: 36)
						VStack(alignment: .leading, spacing: 2) {
							Text(NSLocalizedString("Inoreader OAuth 2.0", comment: "Inoreader OAuth title"))
								.font(.headline)
							Text(NSLocalizedString("Sign in securely via Inoreader’s web authorization page.", comment: "Inoreader OAuth subtitle"))
								.font(.footnote)
								.foregroundStyle(.secondary)
						}
					}
					.padding(.vertical, 4)
				}

				Section {
					TextField(NSLocalizedString("App ID (Client ID)", comment: "Inoreader App ID"), text: $appID)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
					SecureField(NSLocalizedString("App Key (Client Secret)", comment: "Inoreader App Key"), text: $appKey)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
				} header: {
					Text(NSLocalizedString("Application Credentials", comment: "Inoreader OAuth credentials section"))
				} footer: {
					Text(NSLocalizedString("Your App ID and App Key sync via iCloud and iCloud Keychain.", comment: "Inoreader OAuth sync footer"))
				}

				Section {
					HStack {
						Text(InoreaderOAuthConfiguration.defaultRedirectURI)
							.font(.system(.footnote, design: .monospaced))
						Spacer()
						Button(copiedRedirectURI
							   ? NSLocalizedString("Copied", comment: "Copied redirect URI")
							   : NSLocalizedString("Copy", comment: "Copy redirect URI")) {
							copyRedirectURI()
						}
						.buttonStyle(.borderless)
					}

					Link(NSLocalizedString("Open Inoreader Developer Preferences", comment: "Open Inoreader Developer Portal"), destination: InoreaderOAuthConfiguration.developerPortalURL)
				} header: {
					Text(NSLocalizedString("Redirect URI", comment: "Redirect URI header"))
				} footer: {
					Text(NSLocalizedString("Create an app in Inoreader Preferences → Developer and paste this Redirect URI.", comment: "Inoreader OAuth redirect instructions"))
				}

				if let errorMessage {
					Section {
						Text(errorMessage)
							.font(.footnote)
							.foregroundStyle(.red)
					}
				}

				Section {
					Button {
						saveAndAuthorize()
					} label: {
						Text(NSLocalizedString("Authorize in Browser", comment: "Authorize Inoreader button"))
							.frame(maxWidth: .infinity)
					}
					.disabled(!canAuthorize)
				}
			}
			.navigationTitle(isReauthorizing
							 ? NSLocalizedString("Re-authorize Inoreader", comment: "Inoreader OAuth reauth title")
							 : NSLocalizedString("Sign in to Inoreader", comment: "Inoreader OAuth title"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(NSLocalizedString("Cancel", comment: "Cancel button")) {
						onCancel()
					}
				}
			}
		}
	}
	#endif

	private func copyRedirectURI() {
		#if os(macOS)
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(InoreaderOAuthConfiguration.defaultRedirectURI, forType: .string)
		#else
		UIPasteboard.general.string = InoreaderOAuthConfiguration.defaultRedirectURI
		#endif
		copiedRedirectURI = true
		Task { @MainActor in
			try? await Task.sleep(for: .seconds(2))
			copiedRedirectURI = false
		}
	}

	private func saveAndAuthorize() {
		errorMessage = nil
		do {
			try InoreaderOAuthConfiguration.saveCustomCredentials(appID: appID, appKey: appKey)
			onAuthorize()
		} catch {
			errorMessage = error.localizedDescription
		}
	}
}
