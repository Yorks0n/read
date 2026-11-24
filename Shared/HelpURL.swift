//
//  HelpURL.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 9/29/25.
//  Copyright © 2025 Ranchero Software. All rights reserved.
//

import Foundation

enum HelpURL {

	case helpHome
	case website
	case releaseNotes
	case howToSupportNetNewsWire
	case githubRepo
	case bugTracker
	case discourse
	case themesGallery
	case technotes
	case privacyPolicy

	var rawValue: String {
		switch self {
		case .helpHome, .privacyPolicy:
			return "https://github.com/Yorks0n/read#readme"
		case .website, .howToSupportNetNewsWire, .githubRepo:
			return "https://github.com/Yorks0n/read"
		case .releaseNotes:
			return "https://github.com/Yorks0n/read/releases"
		case .bugTracker:
			return "https://github.com/Yorks0n/read/issues"
		case .discourse:
			return "https://github.com/Yorks0n/read/discussions"
		case .themesGallery:
			return "https://dave-atx.github.io/nnw-theme-marketplace/"
		case .technotes:
			return "https://github.com/Yorks0n/read/tree/main/Technotes"
		}
	}

#if os(macOS)
	@MainActor func open() {
		Browser.open(self.rawValue, inBackground: false)
	}
#endif
}
