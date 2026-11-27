//
//  ArticleActivityItemSource.swift
//  NetNewsWire-iOS
//
//  Created by Maurice Parker on 9/20/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import UIKit
import LinkPresentation

final class ArticleActivityItemSource: NSObject, UIActivityItemSource, @unchecked Sendable {

	private let url: URL
	private let subject: String?

	init(url: URL, subject: String?) {
		self.url = url
		self.subject = subject
	}

	func activityViewControllerPlaceholderItem(_: UIActivityViewController) -> Any {
		return url
	}

	func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
		return url
	}

	func activityViewController(_ activityViewController: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
		return subject ?? ""
	}

	func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
		guard let scheme = url.scheme?.lowercased(),
			  (scheme == "http" || scheme == "https"),
			  url.host != nil else {
			return nil
		}
		let metadata = LPLinkMetadata()
		metadata.originalURL = url
		metadata.url = url
		if let subject = subject?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty {
			metadata.title = subject
		}
		return metadata
	}

}
