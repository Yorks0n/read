//
//  ExtractedWebArticle.swift
//  WebExtractor
//

import Foundation
import Articles
import RSParser

public enum WebExtractionError: Error, LocalizedError, Sendable {
	case invalidURL
	case httpError(statusCode: Int)
	case emptyResponse
	case extractionFailed(String)
	case timeout

	public var errorDescription: String? {
		switch self {
		case .invalidURL:
			return "The provided URL is invalid."
		case .httpError(let statusCode):
			return "Failed to fetch page (HTTP \(statusCode))."
		case .emptyResponse:
			return "The web page returned no readable content."
		case .extractionFailed(let reason):
			return "Could not extract article content: \(reason)"
		case .timeout:
			return "Timed out while loading the web page."
		}
	}
}

public enum WebExtractionPolicy: Sendable {
	/// Fast HTTP + pure-Swift extraction first; automatically falls back to offscreen WKWebView for SPA / sparse pages.
	case automatic
	/// Pure HTTP + Swift extraction only (safe for headless tests or extensions with tight memory limits).
	case fastHTMLOnly
	/// Always render via offscreen WKWebView before extracting DOM content.
	case webViewOnly
}

public struct ExtractedWebArticle: Equatable, Sendable {
	public let canonicalURL: URL
	public let sourceURL: URL
	public let title: String
	public let author: String?
	public let siteName: String?
	public let datePublished: Date?
	public let dateModified: Date?
	public let summary: String?
	public let leadImageURL: String?
	public let contentHTML: String
	public let plainText: String
	public let language: String?

	public init(
		canonicalURL: URL,
		sourceURL: URL,
		title: String,
		author: String?,
		siteName: String?,
		datePublished: Date?,
		dateModified: Date?,
		summary: String?,
		leadImageURL: String?,
		contentHTML: String,
		plainText: String,
		language: String? = nil
	) {
		self.canonicalURL = canonicalURL
		self.sourceURL = sourceURL
		self.title = title
		self.author = author
		self.siteName = siteName
		self.datePublished = datePublished
		self.dateModified = dateModified
		self.summary = summary
		self.leadImageURL = leadImageURL
		self.contentHTML = contentHTML
		self.plainText = plainText
		self.language = language
	}

	/// Converts the extracted web article into a NetNewsWire `ParsedItem` ready for persistence in `ArticlesDatabase`.
	public func toParsedItem(feedURL: String = SyntheticFeedIdentifier.defaultReadLaterFeedURL) -> ParsedItem {
		let normalizedID = URLNormalizer.canonicalKey(for: canonicalURL)
		let resolvedAuthorName = author?.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolvedSiteName = siteName?.trimmingCharacters(in: .whitespacesAndNewlines)
		let displayAuthor = (resolvedAuthorName?.isEmpty == false ? resolvedAuthorName : nil) ?? resolvedSiteName

		let authors: Set<ParsedAuthor>?
		if let displayAuthor, !displayAuthor.isEmpty {
			authors = Set([ParsedAuthor(name: displayAuthor, url: canonicalURL.host.map { "https://\($0)" }, avatarURL: nil, emailAddress: nil)])
		} else {
			authors = nil
		}

		return ParsedItem(
			syncServiceID: nil,
			uniqueID: normalizedID,
			feedURL: feedURL,
			url: canonicalURL.absoluteString,
			externalURL: sourceURL.absoluteString,
			title: title,
			language: language,
			contentHTML: contentHTML,
			contentText: plainText.isEmpty ? nil : plainText,
			markdown: nil,
			summary: summary,
			imageURL: leadImageURL,
			thumbnailURL: leadImageURL,
			bannerImageURL: leadImageURL,
			datePublished: datePublished ?? Date(),
			dateModified: dateModified,
			authors: authors,
			tags: nil,
			attachments: nil
		)
	}
}
