//
//  RillinkAppShortcuts.swift
//  Rillink-iOS
//
//  Makes App Intents available in the Shortcuts app / Spotlight / Siri with no user setup.
//  <https://github.com/Ranchero-Software/Rillink/issues/5248>
//

import AppIntents

struct RillinkAppShortcuts: AppShortcutsProvider {

	static var appShortcuts: [AppShortcut] {
		AppShortcut(
			intent: AddFeedAppIntent(),
			phrases: [
				"Add a feed to \(.applicationName)",
				"Add feed in \(.applicationName)"
			],
			shortTitle: "Add Feed",
			systemImageName: "plus"
		)
		AppShortcut(
			intent: SaveReadLaterAppIntent(),
			phrases: [
				"Save link to \(.applicationName)",
				"Save to Read Later in \(.applicationName)"
			],
			shortTitle: "Save to Read Later",
			systemImageName: "bookmark"
		)
	}
}
