//
//  TimelineCellData.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 2/6/16.
//  Copyright © 2016 Ranchero Software, LLC. All rights reserved.
//

import AppKit
import Articles
import Images

@MainActor struct TimelineCellData {

	private static let noText = NSLocalizedString("(No Text)", comment: "No Text")

	let articleID: String
	let title: String
	let attributedTitle: NSAttributedString
	let text: String
	let dateString: String
	let feedName: String
	let byline: String
	let metadataLine: String
	let showFeedName: TimelineShowFeedName
	let iconImage: IconImage?
	let showIcon: Bool
	let thumbnail: NSImage?
	let showThumbnail: Bool
	let read: Bool
	let starred: Bool
	let isTrashed: Bool
	let canMoveToTrash: Bool

	init(article: Article, showFeedName: TimelineShowFeedName, feedName: String?, byline: String?, iconImage: IconImage?, showIcon: Bool, thumbnail: NSImage?, showThumbnail: Bool) {

		self.articleID = article.articleID
		self.title = ArticleStringFormatter.shared.truncatedTitle(article)
		self.attributedTitle = ArticleStringFormatter.shared.attributedTruncatedTitle(article)
		self.text = Self.summaryText(for: article, title: self.title)
		self.dateString = ArticleStringFormatter.shared.dateString(article.logicalDatePublished)

		if let feedName {
			self.feedName = ArticleStringFormatter.shared.truncatedFeedName(feedName)
		} else {
			self.feedName = ""
		}

		if let byline, !byline.isEmpty {
			self.byline = byline
		} else {
			self.byline = self.feedName
		}

		self.showFeedName = showFeedName
		self.showIcon = showIcon
		self.iconImage = iconImage
		self.thumbnail = thumbnail
		self.showThumbnail = showThumbnail
		self.read = article.status.read
		self.starred = article.status.starred
		self.isTrashed = article.isTrashedArticle
		self.canMoveToTrash = article.canMoveToTrash

		self.metadataLine = Self.buildMetadataLine(
			article: article,
			sourceLabel: showFeedName == .byline ? self.byline : self.feedName,
			dateString: self.dateString
		)
	}

	/// The article’s summary, or “(No Text)” when it has neither a title nor a summary.
	static func summaryText(for article: Article, title: String) -> String {
		let truncatedSummary = ArticleStringFormatter.shared.truncatedSummary(article)
		if title.isEmpty && truncatedSummary.isEmpty {
			return noText
		}
		return truncatedSummary
	}

	init() {
		self.articleID = ""
		self.title = ""
		self.text = ""
		self.dateString = ""
		self.feedName = ""
		self.byline = ""
		self.metadataLine = ""
		self.showFeedName = .none
		self.showIcon = false
		self.iconImage = nil
		self.thumbnail = nil
		self.showThumbnail = false
		self.read = true
		self.starred = false
		self.isTrashed = false
		self.canMoveToTrash = false
		self.attributedTitle = NSAttributedString()
	}

	private static func buildMetadataLine(article: Article, sourceLabel: String, dateString: String) -> String {
		var parts = [String]()
		let cleanSource = sourceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
		if !cleanSource.isEmpty {
			parts.append(cleanSource)
		}

		if article.isTrashedArticle {
			let trashedDate = article.dateModified ?? article.status.dateArrived
			let relative = relativeTimeString(for: trashedDate)
			parts.append(String(format: NSLocalizedString("Deleted %@", comment: "Trash deleted relative time"), relative))

			let retentionDays = TrashRetentionManager.shared.retentionPeriod.rawValue
			if retentionDays > 0 {
				let elapsedDays = max(0, Calendar.current.dateComponents([.day], from: trashedDate, to: Date()).day ?? 0)
				let remaining = max(0, retentionDays - elapsedDays)
				parts.append(String(format: NSLocalizedString("%dd left", comment: "Trash remaining days"), remaining))
			}
		} else {
			let relative = relativeTimeString(for: article.logicalDatePublished)
			parts.append(relative.isEmpty ? dateString : relative)

			if let readMinutes = estimatedReadingMinutes(for: article) {
				parts.append(String(format: NSLocalizedString("%d min read", comment: "Estimated reading time"), readMinutes))
			}
		}

		return parts.joined(separator: " · ")
	}

	private static func relativeTimeString(for date: Date) -> String {
		let interval = Date().timeIntervalSince(date)
		if interval < 60 {
			return NSLocalizedString("Just now", comment: "Relative time just now")
		}
		if interval < 3600 {
			let mins = Int(interval / 60)
			return String(format: NSLocalizedString("%dm ago", comment: "Minutes ago"), mins)
		}
		if interval < 86400 {
			let hours = Int(interval / 3600)
			return String(format: NSLocalizedString("%dh ago", comment: "Hours ago"), hours)
		}
		if interval < 86400 * 7 {
			let days = Int(interval / 86400)
			return String(format: NSLocalizedString("%dd ago", comment: "Days ago"), days)
		}
		return ArticleStringFormatter.shared.dateString(date)
	}

	private static func estimatedReadingMinutes(for article: Article) -> Int? {
		let source = article.contentText ?? article.contentHTML ?? article.summary ?? ""
		guard !source.isEmpty else {
			return nil
		}
		// Fast heuristic: strip tags roughly and count words + CJK characters without heavy regex.
		var inTag = false
		var latinWordCount = 0
		var inWord = false
		var cjkCount = 0
		for scalar in source.unicodeScalars {
			if scalar == "<" {
				inTag = true
				inWord = false
				continue
			}
			if scalar == ">" {
				inTag = false
				continue
			}
			if inTag {
				continue
			}
			if (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) {
				cjkCount += 1
				inWord = false
			} else if CharacterSet.alphanumerics.contains(scalar) {
				if !inWord {
					latinWordCount += 1
					inWord = true
				}
			} else {
				inWord = false
			}
		}

		let totalUnits = Double(latinWordCount) / 220.0 + Double(cjkCount) / 420.0
		guard totalUnits >= 0.4 else {
			return nil
		}
		return max(1, Int(ceil(totalUnits)))
	}
}
