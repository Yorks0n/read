//
//  SaveReadLaterView.swift
//  NetNewsWire
//

import SwiftUI
import RSCore
import Account
import WebExtractor

/// Cross-platform (macOS + iOS) sheet for saving any web link into Read Later with local content extraction.
struct SaveReadLaterView: View {

	@Environment(\.dismiss) private var dismiss
	@State private var urlString: String
	@State private var customTitle: String
	@State private var extractionMode: ReadLaterExtractionPreference
	@State private var isSaving = false
	@State private var errorMessage: String?
	@State private var saveTask: Task<Void, Never>?

	private let onDismiss: (() -> Void)?

	init(initialURL: String? = nil, initialTitle: String? = nil, onDismiss: (() -> Void)? = nil) {
		self.onDismiss = onDismiss
		var resolvedURL = initialURL ?? ""
		if initialURL == nil && ReadLaterManager.shared.autoFillClipboardURL {
			#if os(iOS)
			if let pasteboardString = UIPasteboard.general.string, pasteboardString.mayBeURL {
				resolvedURL = pasteboardString.normalizedURL
			}
			#elseif os(macOS)
			if let pasteboardString = NSPasteboard.general.string(forType: .string), pasteboardString.mayBeURL {
				resolvedURL = pasteboardString.normalizedURL
			}
			#endif
		}
		_urlString = State(initialValue: resolvedURL)
		_customTitle = State(initialValue: initialTitle ?? "")
		_extractionMode = State(initialValue: ReadLaterManager.shared.defaultExtractionPreference)
	}

	var body: some View {
		#if os(macOS)
		VStack(spacing: 0) {
			formContent
				.formStyle(.grouped)

			Divider()

			HStack(spacing: 12) {
				if isSaving {
					ProgressView()
						.controlSize(.small)
					Text(NSLocalizedString("Extracting article…", comment: "Extracting progress label"))
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
				Spacer()
				Button(NSLocalizedString("Cancel", comment: "Cancel button")) {
					cancelAndClose()
				}
				.keyboardShortcut(.cancelAction)

				Button(NSLocalizedString("Save", comment: "Save button")) {
					saveLink()
				}
				.keyboardShortcut(.defaultAction)
				.disabled(!canSave || isSaving)
			}
			.padding(.horizontal, 20)
			.padding(.vertical, 12)
		}
		.frame(width: 460)
		.fixedSize(horizontal: false, vertical: true)
		#else
		NavigationStack {
			formContent
				.navigationTitle(NSLocalizedString("Save to Read Later", comment: "Save to Read Later title"))
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .cancellationAction) {
						Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {
							cancelAndClose()
						}
					}
					ToolbarItem(placement: .confirmationAction) {
						if isSaving {
							ProgressView()
						} else {
							Button(NSLocalizedString("Save", comment: "Save button")) {
								saveLink()
							}
							.disabled(!canSave)
						}
					}
				}
				.interactiveDismissDisabled(isSaving)
		}
		#endif
	}

	private var formContent: some View {
		Form {
			Section {
				TextField(NSLocalizedString("Article URL", comment: "Read later URL"), text: $urlString)
					#if os(iOS)
					.textContentType(.URL)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					#endif
				TextField(NSLocalizedString("Title (Optional)", comment: "Read later title"), text: $customTitle)
			}

			Section {
				Picker(NSLocalizedString("Extraction Mode", comment: "Extraction mode"), selection: $extractionMode) {
					ForEach(ReadLaterExtractionPreference.allCases) { mode in
						Text(mode.displayName).tag(mode)
					}
				}
			} footer: {
				Text(NSLocalizedString("Extracts full article text locally on-device and saves it to Read Later (synced via iCloud).", comment: "Read later footer"))
			}

			if let errorMessage {
				Section {
					Text(errorMessage)
						.font(.footnote)
						.foregroundStyle(.red)
				}
			}
		}
	}

	private var canSave: Bool {
		urlString.mayBeURL
	}

	private func closeSheet() {
		if let onDismiss {
			onDismiss()
		} else {
			dismiss()
		}
	}

	private func cancelAndClose() {
		saveTask?.cancel()
		saveTask = nil
		isSaving = false
		closeSheet()
	}

	private func saveLink() {
		let normalized = urlString.normalizedURL
		guard !normalized.isEmpty, let url = URL(string: normalized) else {
			errorMessage = WebExtractionError.invalidURL.localizedDescription
			return
		}

		isSaving = true
		errorMessage = nil

		saveTask = Task {
			do {
				_ = try await ReadLaterManager.shared.saveLink(
					url: url,
					customTitle: customTitle.isEmpty ? nil : customTitle,
					policy: extractionMode.policy
				)
				guard !Task.isCancelled else {
					return
				}
				isSaving = false
				saveTask = nil
				closeSheet()
			} catch is CancellationError {
				isSaving = false
				saveTask = nil
			} catch {
				guard !Task.isCancelled else {
					return
				}
				isSaving = false
				saveTask = nil
				errorMessage = error.localizedDescription
			}
		}
	}
}
