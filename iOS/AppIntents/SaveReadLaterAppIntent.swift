//
//  SaveReadLaterAppIntent.swift
//  NetNewsWire-iOS
//

import Foundation
import AppIntents

struct SaveReadLaterAppIntent: AppIntent {

	static let title: LocalizedStringResource = "Save Link to Read Later"
	static let description = IntentDescription("Saves a web link into Read Later for offline reading and iCloud sync.")
	static let openAppWhenRun = false

	@Parameter(title: LocalizedStringResource("URL", comment: "Web link URL"))
	var url: URL

	@Parameter(title: LocalizedStringResource("Title", comment: "Optional title"))
	var title: String?

	static var parameterSummary: some ParameterSummary {
		Summary("Save \(\.$url) to Read Later") {
			\.$title
		}
	}

	func perform() async throws -> some IntentResult & ProvidesDialog {
		guard let extensionContainers = await ExtensionContainersFile.read() else {
			throw AddFeedAppIntentError.noAccounts
		}

		// Prefer iCloud account if present so the saved link syncs to all devices.
		let targetAccount = extensionContainers.accounts.first(where: { $0.type == .cloudKit })
			?? extensionContainers.accounts.first(where: { $0.name == "iCloud" })
			?? extensionContainers.accounts.first
		guard let targetAccount, let containerID = targetAccount.containerID else {
			throw AddFeedAppIntentError.noContainer
		}

		let request = ExtensionFeedAddRequest(
			name: title,
			feedURL: url,
			destinationContainerID: containerID,
			kind: .saveReadLater
		)
		ExtensionFeedAddRequestFile.save(request)

		return .result(dialog: "Saved \(url.absoluteString) to Read Later.")
	}
}
