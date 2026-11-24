//
//  ExtensionFeedAddRequest.swift
//  NetNewsWire-iOS
//
//  Created by Maurice Parker on 2/10/20.
//  Copyright © 2020 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import Account

enum ExtensionAddRequestKind: String, Codable, Sendable {
	case addFeed
	case saveReadLater
}

struct ExtensionFeedAddRequest: Codable {

	enum CodingKeys: String, CodingKey {
		case name
		case feedURL
		case destinationContainerID
		case kind
		case htmlSnapshot
	}

	let name: String?
	let feedURL: URL
	let destinationContainerID: ContainerIdentifier
	let kind: ExtensionAddRequestKind?
	let htmlSnapshot: String?

	var effectiveKind: ExtensionAddRequestKind {
		kind ?? .addFeed
	}

	init(
		name: String?,
		feedURL: URL,
		destinationContainerID: ContainerIdentifier,
		kind: ExtensionAddRequestKind = .addFeed,
		htmlSnapshot: String? = nil
	) {
		self.name = name
		self.feedURL = feedURL
		self.destinationContainerID = destinationContainerID
		self.kind = kind
		self.htmlSnapshot = htmlSnapshot
	}
}
