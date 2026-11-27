//
//  SyntheticFeedIdentifier.swift
//  Articles
//

import Foundation

/// Constants and helpers identifying synthetic (non-RSS) feeds such as Read Later, Email Newsletters, and Trash.
public enum SyntheticFeedIdentifier: Sendable {
	public static let readLaterScheme = "nnw-readlater"
	public static let newsletterScheme = "nnw-newsletter"
	public static let trashScheme = "nnw-trash"

	public static let defaultReadLaterFeedURL = "nnw-readlater://saved"
	public static let defaultNewsletterFeedURL = "nnw-newsletter://inbox"
	public static let defaultTrashFeedURL = "nnw-trash://deleted"

	private static let trashIDPrefix = "trashed|"

	public static func isSyntheticFeedID(_ feedID: String) -> Bool {
		isReadLaterFeedID(feedID) || isNewsletterFeedID(feedID) || isTrashFeedID(feedID)
	}

	public static func isReadLaterFeedID(_ feedID: String) -> Bool {
		feedID.hasPrefix("\(readLaterScheme)://")
	}

	public static func isNewsletterFeedID(_ feedID: String) -> Bool {
		feedID.hasPrefix("\(newsletterScheme)://")
	}

	public static func isTrashFeedID(_ feedID: String) -> Bool {
		feedID.hasPrefix("\(trashScheme)://")
	}

	/// Encodes the original synthetic feedID and uniqueID inside a trashed item's `uniqueID`
	/// so restoring from Trash returns the article to its exact original feed with its original ID.
	public static func makeTrashUniqueID(originalFeedID: String, originalUniqueID: String) -> String {
		"\(trashIDPrefix)\(originalFeedID)|\(originalUniqueID)"
	}

	public static func parseTrashUniqueID(_ trashUniqueID: String) -> (originalFeedID: String, originalUniqueID: String)? {
		guard trashUniqueID.hasPrefix(trashIDPrefix) else {
			return nil
		}
		let remainder = trashUniqueID.dropFirst(trashIDPrefix.count)
		guard let separator = remainder.firstIndex(of: "|") else {
			return nil
		}
		let feedID = String(remainder[..<separator])
		let uniqueID = String(remainder[remainder.index(after: separator)...])
		guard !feedID.isEmpty, !uniqueID.isEmpty else {
			return nil
		}
		return (feedID, uniqueID)
	}
}

public extension Article {

	var isSyntheticContent: Bool {
		SyntheticFeedIdentifier.isSyntheticFeedID(feedID)
	}

	var isReadLaterArticle: Bool {
		SyntheticFeedIdentifier.isReadLaterFeedID(feedID)
	}

	var isNewsletterArticle: Bool {
		SyntheticFeedIdentifier.isNewsletterFeedID(feedID)
	}

	var isTrashedArticle: Bool {
		SyntheticFeedIdentifier.isTrashFeedID(feedID)
	}

	/// Whether this article belongs to a user-managed synthetic feed (Read Later / Newsletters)
	/// and can be moved to Trash.
	var canMoveToTrash: Bool {
		isReadLaterArticle || isNewsletterArticle
	}

	/// Whether this article (RSS or Newsletter) can be added directly into Inbox (Read Later).
	var canAddToInbox: Bool {
		!isSyntheticContent || isNewsletterArticle
	}
}
