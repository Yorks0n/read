//
//  HTMLContentExtractor.swift
//  WebExtractor
//

import Foundation

/// Pure-Swift L1 HTML metadata and main-content extractor.
/// Handles OpenGraph/JSON-LD metadata, boilerplate stripping, lazy-loaded images, and relative URL resolution.
public struct HTMLContentExtractor: Sendable {

	public init() {}

	public func extract(from html: String, url: URL) throws -> ExtractedWebArticle {
		guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			throw WebExtractionError.emptyResponse
		}

		let metadata = extractMetadata(from: html, baseURL: url)
		let canonicalURL = metadata.canonicalURL.map(URLNormalizer.normalize) ?? URLNormalizer.normalize(url)

		let cleanedBody = extractMainHTML(from: html, baseURL: canonicalURL)
		let plainText = Self.stripHTMLToPlainText(cleanedBody)

		let title = metadata.title
			?? extractFirstHeading(from: cleanedBody)
			?? canonicalURL.host
			?? canonicalURL.absoluteString

		let summary: String?
		if let metaDesc = metadata.description, !metaDesc.isEmpty {
			summary = metaDesc
		} else if !plainText.isEmpty {
			summary = String(plainText.prefix(240))
		} else {
			summary = nil
		}

		let leadImage = metadata.imageURL ?? extractFirstImageURL(from: cleanedBody)

		return ExtractedWebArticle(
			canonicalURL: canonicalURL,
			sourceURL: url,
			title: title,
			author: metadata.author,
			siteName: metadata.siteName ?? canonicalURL.host,
			datePublished: metadata.datePublished,
			dateModified: metadata.dateModified,
			summary: summary,
			leadImageURL: leadImage,
			contentHTML: cleanedBody,
			plainText: plainText,
			language: metadata.language
		)
	}
}

// MARK: - Metadata Extraction

private extension HTMLContentExtractor {

	struct PageMetadata {
		var title: String?
		var author: String?
		var siteName: String?
		var description: String?
		var imageURL: String?
		var canonicalURL: URL?
		var datePublished: Date?
		var dateModified: Date?
		var language: String?
	}

	func extractMetadata(from html: String, baseURL: URL) -> PageMetadata {
		var meta = PageMetadata()

		// HTML lang attribute
		if let lang = firstCapture(pattern: #"<html[^>]*\blang\s*=\s*["']([^"']+)["']"#, in: html) {
			meta.language = lang
		}

		// Meta tags (property / name -> content)
		let metaTags = allMetaTags(in: html)
		meta.title = metaTags["og:title"]
			?? metaTags["twitter:title"]
			?? metaTags["citation_title"]
			?? firstCapture(pattern: #"<title[^>]*>([\s\S]*?)</title>"#, in: html).map(Self.decodeHTMLEntities)

		meta.description = metaTags["og:description"]
			?? metaTags["twitter:description"]
			?? metaTags["description"]

		meta.author = metaTags["author"]
			?? metaTags["article:author"]
			?? metaTags["twitter:creator"]
			?? metaTags["byl"]

		meta.siteName = metaTags["og:site_name"]
			?? metaTags["application-name"]

		if let rawImage = metaTags["og:image"] ?? metaTags["twitter:image"] ?? metaTags["twitter:image:src"] {
			meta.imageURL = resolveURLString(rawImage, relativeTo: baseURL)
		}

		if let pubStr = metaTags["article:published_time"] ?? metaTags["date"] ?? metaTags["pubdate"] ?? metaTags["dc.date.issued"] {
			meta.datePublished = Self.parseISO8601Date(pubStr)
		}

		if let modStr = metaTags["article:modified_time"] ?? metaTags["og:updated_time"] {
			meta.dateModified = Self.parseISO8601Date(modStr)
		}

		// Canonical link
		if let canonicalHref = extractCanonicalHref(from: html),
		   let resolved = URL(string: canonicalHref, relativeTo: baseURL)?.absoluteURL {
			meta.canonicalURL = resolved
		}

		// JSON-LD structured data enrichment
		applyJSONLD(from: html, baseURL: baseURL, to: &meta)

		// WeChat Official Account (mp.weixin.qq.com) specific metadata fallbacks
		if baseURL.host?.lowercased().contains("weixin.qq.com") == true || html.contains("id=\"js_content\"") {
			applyWeChatMetadata(from: html, to: &meta)
		}

		// Normalize whitespace in title/author/description
		meta.title = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines)
		if meta.title?.isEmpty == true {
			meta.title = nil
		}
		meta.author = meta.author?.trimmingCharacters(in: .whitespacesAndNewlines)
		if meta.author?.isEmpty == true {
			meta.author = nil
		}
		meta.description = meta.description?.trimmingCharacters(in: .whitespacesAndNewlines)

		return meta
	}

	func allMetaTags(in html: String) -> [String: String] {
		var result = [String: String]()
		guard let regex = try? NSRegularExpression(pattern: #"<meta\b[^>]*>"#, options: [.caseInsensitive]) else {
			return result
		}
		let nsHTML = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
		for match in matches {
			let tag = nsHTML.substring(with: match.range)
			let key = (attributeValue(named: "property", in: tag) ?? attributeValue(named: "name", in: tag))?.lowercased()
			let value = attributeValue(named: "content", in: tag)
			if let key, let value, !value.isEmpty, result[key] == nil {
				result[key] = Self.decodeHTMLEntities(value)
			}
		}
		return result
	}

	func extractCanonicalHref(from html: String) -> String? {
		guard let regex = try? NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: [.caseInsensitive]) else {
			return nil
		}
		let nsHTML = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
		for match in matches {
			let tag = nsHTML.substring(with: match.range)
			if let rel = attributeValue(named: "rel", in: tag)?.lowercased(),
			   rel.split(separator: " ").contains("canonical"),
			   let href = attributeValue(named: "href", in: tag),
			   !href.isEmpty {
				return Self.decodeHTMLEntities(href)
			}
		}
		return nil
	}

	func applyJSONLD(from html: String, baseURL: URL, to meta: inout PageMetadata) {
		guard let regex = try? NSRegularExpression(
			pattern: #"<script[^>]*type\s*=\s*["']application/ld\+json["'][^>]*>([\s\S]*?)</script>"#,
			options: [.caseInsensitive]
		) else {
			return
		}
		let nsHTML = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
		for match in matches {
			guard match.numberOfRanges > 1 else {
				continue
			}
			let rawJSON = nsHTML.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
			guard let data = rawJSON.data(using: .utf8),
				  let object = try? JSONSerialization.jsonObject(with: data) else {
				continue
			}
			let dicts = flattenJSONLDObjects(object)
			for dict in dicts {
				if meta.title == nil, let headline = dict["headline"] as? String {
					meta.title = headline
				}
				if meta.author == nil {
					if let authorDict = dict["author"] as? [String: Any], let name = authorDict["name"] as? String {
						meta.author = name
					} else if let authorList = dict["author"] as? [[String: Any]], let name = authorList.first?["name"] as? String {
						meta.author = name
					} else if let authorStr = dict["author"] as? String {
						meta.author = authorStr
					}
				}
				if meta.datePublished == nil, let pub = dict["datePublished"] as? String {
					meta.datePublished = Self.parseISO8601Date(pub)
				}
				if meta.dateModified == nil, let mod = dict["dateModified"] as? String {
					meta.dateModified = Self.parseISO8601Date(mod)
				}
				if meta.imageURL == nil {
					if let imgStr = dict["image"] as? String {
						meta.imageURL = resolveURLString(imgStr, relativeTo: baseURL)
					} else if let imgDict = dict["image"] as? [String: Any], let imgStr = imgDict["url"] as? String {
						meta.imageURL = resolveURLString(imgStr, relativeTo: baseURL)
					} else if let imgList = dict["image"] as? [String], let first = imgList.first {
						meta.imageURL = resolveURLString(first, relativeTo: baseURL)
					}
				}
			}
		}
	}

	func flattenJSONLDObjects(_ object: Any) -> [[String: Any]] {
		if let dict = object as? [String: Any] {
			var list = [dict]
			if let graph = dict["@graph"] as? [[String: Any]] {
				list.append(contentsOf: graph)
			}
			return list
		}
		if let array = object as? [[String: Any]] {
			return array
		}
		return []
	}

	func applyWeChatMetadata(from html: String, to meta: inout PageMetadata) {
		if meta.title == nil || meta.title?.isEmpty == true {
			if let activityName = firstCapture(pattern: #"<h1\b[^>]*\bid\s*=\s*["']activity-name["'][^>]*>([\s\S]*?)</h1>"#, in: html) {
				let cleaned = Self.stripHTMLToPlainText(activityName)
				if !cleaned.isEmpty {
					meta.title = cleaned
				}
			} else if let jsTitle = firstCapture(pattern: #"var\s+msg_title\s*=\s*['"]([^'"]+)['"]"#, in: html) {
				let cleaned = Self.decodeHTMLEntities(jsTitle).trimmingCharacters(in: .whitespacesAndNewlines)
				if !cleaned.isEmpty {
					meta.title = cleaned
				}
			}
		}

		if meta.author == nil || meta.author?.isEmpty == true {
			if let jsName = firstCapture(pattern: #"<a\b[^>]*\bid\s*=\s*["']js_name["'][^>]*>([\s\S]*?)</a>"#, in: html) {
				let cleaned = Self.stripHTMLToPlainText(jsName)
				if !cleaned.isEmpty {
					meta.author = cleaned
				}
			} else if let nickname = firstCapture(pattern: #"var\s+nickname\s*=\s*(?:htmlDecode\()?['"]([^'"]+)['"]"#, in: html) {
				let cleaned = Self.decodeHTMLEntities(nickname).trimmingCharacters(in: .whitespacesAndNewlines)
				if !cleaned.isEmpty {
					meta.author = cleaned
				}
			}
		}

		if meta.datePublished == nil {
			if let ctStr = firstCapture(pattern: #"var\s+ct\s*=\s*['"](\d{9,11})['"]"#, in: html),
			   let timestamp = TimeInterval(ctStr) {
				meta.datePublished = Date(timeIntervalSince1970: timestamp)
			}
		}

		if meta.imageURL == nil {
			if let msgCDNURL = firstCapture(pattern: #"var\s+msg_cdn_url\s*=\s*['"]([^'"]+)['"]"#, in: html) {
				let cleaned = Self.normalizeImageURL(Self.decodeHTMLEntities(msgCDNURL).trimmingCharacters(in: .whitespacesAndNewlines))
				if !cleaned.isEmpty {
					meta.imageURL = cleaned
				}
			}
		} else if let existingImage = meta.imageURL {
			meta.imageURL = Self.normalizeImageURL(existingImage)
		}

		if meta.siteName == nil {
			meta.siteName = "微信公众号"
		}
	}
}

// MARK: - Main Content Extraction & Cleaning

private extension HTMLContentExtractor {

	func extractMainHTML(from html: String, baseURL: URL) -> String {
		// 1. Focus on <body> if present
		var working = firstCapture(pattern: #"<body\b[^>]*>([\s\S]*?)</body>"#, in: html) ?? html

		// 2. Remove non-content elements globally
		working = removeTagBlocks(
			named: ["script", "style", "noscript", "template", "iframe", "form", "nav", "footer", "aside", "button", "dialog"],
			from: working
		)
		working = replaceRegex(#"<!--[\s\S]*?-->"#, in: working, with: "")

		// 3. Pick best semantic container using balanced tag-depth scanning
		// (handles deeply nested <div>/<section> trees such as WeChat #js_content without premature truncation).
		if let wechatBody = extractBalancedContainers(
			openingTagPattern: #"<div\b[^>]*\bid\s*=\s*["']js_content["'][^>]*>"#,
			tagName: "div",
			in: working
		).first, !Self.stripHTMLToPlainText(wechatBody).isEmpty {
			working = wechatBody
		} else {
			let candidates = extractCandidateContainers(from: working)
			if let best = candidates.max(by: { scoreCandidate($0) < scoreCandidate($1) }),
			   scoreCandidate(best) > 40 {
				working = best
			}
		}

		// 4. Reveal hidden content containers (e.g. WeChat ships visibility:hidden; opacity:0)
		working = unhideContentStyles(in: working)

		// 5. Promote lazy-loaded images (data-src / data-original / data-lazy-src) to src and set no-referrer
		working = promoteLazyImages(in: working)

		// 6. Rewrite relative src/href URLs to absolute URLs
		working = rewriteRelativeURLs(in: working, baseURL: baseURL)

		// 7. Remove inline event handlers (onclick, onload, etc.)
		working = replaceRegex(#"\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#, in: working, with: "")

		return working.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	func extractCandidateContainers(from html: String) -> [String] {
		var candidates = [String]()

		// Semantic tags: <article> and <main>
		for tag in ["article", "main"] {
			let openingPattern = "<\(tag)\\b[^>]*>"
			candidates.append(contentsOf: extractBalancedContainers(openingTagPattern: openingPattern, tagName: tag, in: html))
		}

		// Common content container id/class patterns (WeChat, Substack, WordPress, Ghost, Zhihu, etc.)
		let contentHints = [
			#"id\s*=\s*["'](?:js_content|article-content|post-content|main-content|content|article-body)["']"#,
			#"class\s*=\s*["'][^"']*(?:entry-content|post-content|article-content|article-body|rich_media_content|markdown-body|prose|story-body|Post-RichTextContainer)[^"']*["']"#
		]
		for tag in ["div", "section"] {
			for hint in contentHints {
				let openingPattern = "<\(tag)\\b[^>]*\(hint)[^>]*>"
				candidates.append(contentsOf: extractBalancedContainers(openingTagPattern: openingPattern, tagName: tag, in: html))
			}
		}

		return candidates
	}

	/// Extracts the full inner HTML of balanced `<tagName>...</tagName>` elements matching `openingTagPattern`,
	/// properly accounting for arbitrary nested occurrences of `<tagName>`.
	func extractBalancedContainers(openingTagPattern: String, tagName: String, in html: String) -> [String] {
		guard let openRegex = try? NSRegularExpression(pattern: openingTagPattern, options: [.caseInsensitive]),
			  let tokenRegex = try? NSRegularExpression(pattern: #"<(/?)"# + NSRegularExpression.escapedPattern(for: tagName) + #"\b[^>]*>"#, options: [.caseInsensitive]) else {
			return []
		}
		let nsHTML = html as NSString
		let fullRange = NSRange(location: 0, length: nsHTML.length)
		let openMatches = openRegex.matches(in: html, range: fullRange)
		guard !openMatches.isEmpty else {
			return []
		}

		var results = [String]()
		for openMatch in openMatches {
			let openTagText = nsHTML.substring(with: openMatch.range)
			if openTagText.hasSuffix("/>") {
				continue
			}

			let contentStart = openMatch.range.location + openMatch.range.length
			guard contentStart < nsHTML.length else {
				continue
			}

			var depth = 1
			var contentEnd: Int?
			let searchRange = NSRange(location: contentStart, length: nsHTML.length - contentStart)
			tokenRegex.enumerateMatches(in: html, range: searchRange) { tokenMatch, _, stop in
				guard let tokenMatch else {
					return
				}
				let tokenText = nsHTML.substring(with: tokenMatch.range)
				let isClosing = tokenMatch.numberOfRanges > 1 && tokenMatch.range(at: 1).length > 0
				if isClosing {
					depth -= 1
					if depth == 0 {
						contentEnd = tokenMatch.range.location
						stop.pointee = true
					}
				} else if !tokenText.hasSuffix("/>") {
					depth += 1
				}
			}

			if let contentEnd, contentEnd > contentStart {
				let inner = nsHTML.substring(with: NSRange(location: contentStart, length: contentEnd - contentStart))
				results.append(inner)
			}
		}
		return results
	}

	func unhideContentStyles(in html: String) -> String {
		var result = html
		result = replaceRegex(#"\bvisibility\s*:\s*hidden(?:\s*!important)?\s*;?"#, in: result, with: "")
		result = replaceRegex(#"\bopacity\s*:\s*0(?:\.0+)?(?:\s*!important)?\s*;?"#, in: result, with: "")
		return result
	}

	func scoreCandidate(_ fragment: String) -> Int {
		let plainText = Self.stripHTMLToPlainText(fragment)
		let paragraphCount = countMatches(pattern: #"<p\b"#, in: fragment)
		let headingCount = countMatches(pattern: #"<h[1-6]\b"#, in: fragment)
		let linkCount = countMatches(pattern: #"<a\b"#, in: fragment)
		let imageCount = countMatches(pattern: #"<img\b"#, in: fragment)

		var score = min(plainText.count / 10, 400)
		score += paragraphCount * 20
		score += headingCount * 10
		score += min(imageCount * 15, 60)

		// Penalize link-heavy navigation blocks
		if plainText.count > 0 && linkCount > 5 {
			let linksPer100Chars = Double(linkCount) / (Double(plainText.count) / 100.0)
			if linksPer100Chars > 2.5 {
				score -= Int(linksPer100Chars * 25)
			}
		}

		return score
	}

	func promoteLazyImages(in html: String) -> String {
		guard let regex = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive]) else {
			return html
		}
		let nsHTML = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
		guard !matches.isEmpty else {
			return html
		}

		let result = NSMutableString(string: html)
		for match in matches.reversed() {
			var tag = nsHTML.substring(with: match.range)
			let rawLazySrc = attributeValue(named: "data-src", in: tag)
				?? attributeValue(named: "data-original", in: tag)
				?? attributeValue(named: "data-lazy-src", in: tag)
				?? attributeValue(named: "data-actualsrc", in: tag)
				?? attributeValue(named: "data-original-src", in: tag)

			let lazySrc = rawLazySrc
				.map { Self.normalizeImageURL(Self.decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
				.flatMap { $0.isEmpty ? nil : $0 }

			let rawExistingSrc = attributeValue(named: "src", in: tag)
			let decodedExistingSrc = rawExistingSrc.map { Self.decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }

			let needsReplacement = Self.shouldReplaceImageSource(existingSrc: decodedExistingSrc, lazySrc: lazySrc)

			if needsReplacement, let lazySrc {
				let escapedSrc = Self.escapeHTMLAttribute(lazySrc)
				if rawExistingSrc != nil {
					tag = replacingAttribute(named: "src", in: tag, with: "src=\"\(escapedSrc)\"")
				} else {
					tag = insertingIntoOpeningImgTag(" src=\"\(escapedSrc)\"", in: tag)
				}
				// Remove any stale srcset that might point to a placeholder or incompatible variant.
				tag = removingAttribute(named: "srcset", in: tag)
			} else if let decodedExistingSrc, !decodedExistingSrc.isEmpty {
				let normalizedExisting = Self.normalizeImageURL(decodedExistingSrc)
				if normalizedExisting != decodedExistingSrc {
					let escapedSrc = Self.escapeHTMLAttribute(normalizedExisting)
					tag = replacingAttribute(named: "src", in: tag, with: "src=\"\(escapedSrc)\"")
				}
			}

			if attributeValue(named: "referrerpolicy", in: tag) == nil {
				tag = insertingIntoOpeningImgTag(" referrerpolicy=\"no-referrer\"", in: tag)
			}

			result.replaceCharacters(in: match.range, with: tag)
		}
		return result as String
	}

	func rewriteRelativeURLs(in html: String, baseURL: URL) -> String {
		guard let regex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_:\-])(src|href)\s*=\s*(["'])([^"']+)\2"#, options: [.caseInsensitive]) else {
			return html
		}
		let nsHTML = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
		guard !matches.isEmpty else {
			return html
		}

		let result = NSMutableString(string: html)
		for match in matches.reversed() {
			guard match.numberOfRanges >= 4 else {
				continue
			}
			let attrName = nsHTML.substring(with: match.range(at: 1))
			let quote = nsHTML.substring(with: match.range(at: 2))
			let rawValue = nsHTML.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)

			if rawValue.isEmpty
				|| rawValue.hasPrefix("#")
				|| rawValue.hasPrefix("mailto:")
				|| rawValue.hasPrefix("javascript:")
				|| rawValue.hasPrefix("data:")
				|| rawValue.hasPrefix("http://")
				|| rawValue.hasPrefix("https://") {
				continue
			}

			if let resolved = resolveURLString(rawValue, relativeTo: baseURL) {
				let replacement = "\(attrName)=\(quote)\(resolved)\(quote)"
				result.replaceCharacters(in: match.range, with: replacement)
			}
		}
		return result as String
	}

	func resolveURLString(_ rawValue: String, relativeTo baseURL: URL) -> String? {
		let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return nil
		}
		if trimmed.hasPrefix("//") {
			let scheme = baseURL.scheme ?? "https"
			return "\(scheme):\(trimmed)"
		}
		return URL(string: trimmed, relativeTo: baseURL)?.absoluteURL.absoluteString
	}

	func extractFirstHeading(from html: String) -> String? {
		guard let raw = firstCapture(pattern: #"<h1\b[^>]*>([\s\S]*?)</h1>"#, in: html) else {
			return nil
		}
		let text = Self.stripHTMLToPlainText(raw)
		return text.isEmpty ? nil : text
	}

	func extractFirstImageURL(from html: String) -> String? {
		guard let imgTag = firstMatch(pattern: #"<img\b[^>]*>"#, in: html) else {
			return nil
		}
		guard let rawSrc = attributeValue(named: "src", in: imgTag) else {
			return nil
		}
		let decoded = Self.normalizeImageURL(Self.decodeHTMLEntities(rawSrc).trimmingCharacters(in: .whitespacesAndNewlines))
		guard decoded.hasPrefix("http://") || decoded.hasPrefix("https://") else {
			return nil
		}
		return decoded
	}

	func removeTagBlocks(named tagNames: [String], from html: String) -> String {
		var result = html
		for tag in tagNames {
			result = replaceRegex("<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", in: result, with: "")
			result = replaceRegex("<\(tag)\\b[^>]*/>", in: result, with: "")
		}
		return result
	}

	func attributeValue(named name: String, in tag: String) -> String? {
		let pattern = #"(?<![A-Za-z0-9_:\-])"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let nsTag = tag as NSString
		guard let match = regex.firstMatch(in: tag, range: NSRange(location: 0, length: nsTag.length)) else {
			return nil
		}
		for groupIndex in 1..<match.numberOfRanges {
			let range = match.range(at: groupIndex)
			if range.location != NSNotFound {
				return nsTag.substring(with: range)
			}
		}
		return nil
	}

	func replacingAttribute(named name: String, in tag: String, with replacement: String) -> String {
		let pattern = #"(?<![A-Za-z0-9_:\-])"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return tag
		}
		let nsTag = tag as NSString
		let matches = regex.matches(in: tag, range: NSRange(location: 0, length: nsTag.length))
		guard !matches.isEmpty else {
			return tag
		}
		let mutable = NSMutableString(string: tag)
		for match in matches.reversed() {
			mutable.replaceCharacters(in: match.range, with: replacement)
		}
		return mutable as String
	}

	func removingAttribute(named name: String, in tag: String) -> String {
		let pattern = #"\s+"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#
		return replaceRegex(pattern, in: tag, with: "")
	}

	func insertingIntoOpeningImgTag(_ attributes: String, in tag: String) -> String {
		guard let range = tag.range(of: "<img", options: [.caseInsensitive, .anchored])
			?? tag.range(of: "<img", options: [.caseInsensitive]) else {
			return tag
		}
		var result = tag
		result.insert(contentsOf: attributes, at: range.upperBound)
		return result
	}

	static func shouldReplaceImageSource(existingSrc: String?, lazySrc: String?) -> Bool {
		guard let lazySrc, !lazySrc.isEmpty else {
			return false
		}
		guard let existingSrc, !existingSrc.isEmpty else {
			return true
		}
		let lowerExisting = existingSrc.lowercased()
		if lowerExisting.hasPrefix("data:")
			|| lowerExisting.hasPrefix("about:")
			|| lowerExisting.hasPrefix("javascript:")
			|| lowerExisting.contains("placeholder")
			|| lowerExisting.contains("spacer")
			|| lowerExisting.contains("blank.gif")
			|| lowerExisting.contains("grey.gif")
			|| lowerExisting.contains("res.wx.qq.com") {
			return true
		}
		let lowerLazy = lazySrc.lowercased()
		if (lowerLazy.contains("mmbiz.qpic.cn") || lowerLazy.contains("mmbiz.qlogo.cn")) && existingSrc != lazySrc {
			return true
		}
		return false
	}

	static func normalizeImageURL(_ rawURL: String) -> String {
		var urlString = rawURL
		let lower = urlString.lowercased()
		if lower.hasPrefix("http://mmbiz.qpic.cn/") || lower.hasPrefix("http://mmbiz.qlogo.cn/") {
			urlString = "https://" + urlString.dropFirst("http://".count)
		}
		if urlString.lowercased().contains("tp=wxpic") {
			urlString = urlString.replacingOccurrences(of: "tp=wxpic", with: "tp=webp", options: [.caseInsensitive])
		}
		return urlString
	}

	static func escapeHTMLAttribute(_ value: String) -> String {
		value
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "\"", with: "&quot;")
	}

	func firstMatch(pattern: String, in text: String) -> String? {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let nsText = text as NSString
		guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
			return nil
		}
		return nsText.substring(with: match.range)
	}

	func firstCapture(pattern: String, in text: String) -> String? {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let nsText = text as NSString
		guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
			  match.numberOfRanges > 1,
			  match.range(at: 1).location != NSNotFound else {
			return nil
		}
		return nsText.substring(with: match.range(at: 1))
	}

	func allCaptures(pattern: String, in text: String) -> [String] {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return []
		}
		let nsText = text as NSString
		let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
		return matches.compactMap { match in
			guard match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else {
				return nil
			}
			return nsText.substring(with: match.range(at: 1))
		}
	}

	func countMatches(pattern: String, in text: String) -> Int {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return 0
		}
		return regex.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
	}

	func replaceRegex(_ pattern: String, in text: String, with replacement: String) -> String {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return text
		}
		let range = NSRange(location: 0, length: (text as NSString).length)
		return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
	}
}

// MARK: - Shared Text / Date Utilities

public extension HTMLContentExtractor {

	static func stripHTMLToPlainText(_ html: String) -> String {
		var text = html
		if let regex = try? NSRegularExpression(pattern: #"<(br|p|div|li|h[1-6]|tr)[^>]*>"#, options: [.caseInsensitive]) {
			text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "\n")
		}
		if let regex = try? NSRegularExpression(pattern: #"<[^>]+>"#, options: []) {
			text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ")
		}
		text = decodeHTMLEntities(text)
		if let wsRegex = try? NSRegularExpression(pattern: #"[ \t\r\f\v]+"#, options: []) {
			text = wsRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ")
		}
		if let nlRegex = try? NSRegularExpression(pattern: #"\n\s*\n+"#, options: []) {
			text = nlRegex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "\n\n")
		}
		return text.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func decodeHTMLEntities(_ input: String) -> String {
		var s = input
		let named: [(String, String)] = [
			("&amp;", "&"),
			("&lt;", "<"),
			("&gt;", ">"),
			("&quot;", "\""),
			("&#39;", "'"),
			("&apos;", "'"),
			("&nbsp;", " "),
			("&mdash;", "—"),
			("&ndash;", "–"),
			("&hellip;", "…"),
			("&lsquo;", "‘"),
			("&rsquo;", "’"),
			("&ldquo;", "“"),
			("&rdquo;", "”")
		]
		for (entity, replacement) in named {
			s = s.replacingOccurrences(of: entity, with: replacement)
		}

		// Decode numeric character references (decimal and hex)
		if let regex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#, options: []) {
			let ns = s as NSString
			let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
			if !matches.isEmpty {
				let mutable = NSMutableString(string: s)
				for match in matches.reversed() {
					let token = ns.substring(with: match.range(at: 1))
					let codePoint: UInt32?
					if token.lowercased().hasPrefix("x") {
						codePoint = UInt32(token.dropFirst(), radix: 16)
					} else {
						codePoint = UInt32(token, radix: 10)
					}
					if let codePoint, let scalar = UnicodeScalar(codePoint) {
						mutable.replaceCharacters(in: match.range, with: String(scalar))
					}
				}
				s = mutable as String
			}
		}
		return s
	}

	static func parseISO8601Date(_ string: String) -> Date? {
		let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			return nil
		}
		let isoWithFractional = ISO8601DateFormatter()
		isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		if let date = isoWithFractional.date(from: trimmed) {
			return date
		}
		let isoStandard = ISO8601DateFormatter()
		isoStandard.formatOptions = [.withInternetDateTime]
		if let date = isoStandard.date(from: trimmed) {
			return date
		}
		let isoDateOnly = ISO8601DateFormatter()
		isoDateOnly.formatOptions = [.withFullDate]
		return isoDateOnly.date(from: trimmed)
	}
}
