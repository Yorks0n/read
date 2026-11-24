//
//  NewsletterHTMLCleaner.swift
//  EmailImporter
//

import Foundation

/// Cleans newsletter HTML so it renders legibly across NetNewsWire's macOS/iOS themes
/// (including Dark Mode and narrow mobile viewports) while preserving content and inline images.
public struct NewsletterHTMLCleaner: Sendable {

	/// Inline `cid:` images smaller than this limit are embedded as `data:` URIs
	/// so they sync cleanly across macOS and iOS via CloudKit.
	public let maxInlineDataURIBytes: Int

	public init(maxInlineDataURIBytes: Int = 96 * 1024) {
		self.maxInlineDataURIBytes = maxInlineDataURIBytes
	}

	public func clean(message: ParsedEmailMessage) -> String {
		if let htmlBody = message.htmlBody, !htmlBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			let cleaned = cleanHTML(htmlBody, inlineMedia: message.inlineMedia)
			return "<div class=\"nnw-newsletter-article\">\(cleaned)</div>"
		}
		if let plain = message.plainTextBody, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			let html = plainTextToHTML(plain)
			return "<div class=\"nnw-newsletter-article\">\(html)</div>"
		}
		return "<div class=\"nnw-newsletter-article\"><p>(Empty message)</p></div>"
	}

	public func cleanHTML(_ rawHTML: String, inlineMedia: [String: InlineEmailMedia] = [:]) -> String {
		// 1. Extract body content if a full HTML document was supplied
		var html = firstCapture(pattern: #"<body\b[^>]*>([\s\S]*?)</body>"#, in: rawHTML) ?? rawHTML

		// 2. Remove scripts, styles, Outlook conditional comments, forms, and preheader hidden blocks
		html = replaceRegex(#"<!--\[if[^\]]*\]>[\s\S]*?<!\[endif\]-->"#, in: html, with: "")
		html = replaceRegex(#"<!--[\s\S]*?-->"#, in: html, with: "")
		for tag in ["script", "style", "head", "title", "meta", "link", "noscript", "form", "iframe"] {
			html = replaceRegex("<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", in: html, with: "")
			html = replaceRegex("<\(tag)\\b[^>]*/>", in: html, with: "")
		}

		// 3. Remove tracking pixels and zero-size / hidden images
		html = removeTrackingPixels(from: html)

		// 4. Rewrite cid: inline images to base64 data URIs (when within CloudKit-friendly size budget)
		if !inlineMedia.isEmpty {
			html = rewriteCIDImages(in: html, inlineMedia: inlineMedia)
		}

		// 5. Neutralize fixed-width email table attributes and hardcoded light-mode colors
		html = stripFixedLayoutAttributes(in: html)
		html = sanitizeInlineStyles(in: html)

		// 6. Strip inline event handlers
		html = replaceRegex(#"\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#, in: html, with: "")

		return html.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	public static func stripTags(_ html: String) -> String {
		var s = html
		if let regex = try? NSRegularExpression(pattern: #"<[^>]+>"#, options: []) {
			s = regex.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: " ")
		}
		if let ws = try? NSRegularExpression(pattern: #"\s+"#, options: []) {
			s = ws.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: " ")
		}
		return s.trimmingCharacters(in: .whitespacesAndNewlines)
	}
}

private extension NewsletterHTMLCleaner {

	static let trackerURLHints = [
		"/open?",
		"/o?",
		"/track/",
		"open-track",
		"email-open",
		"pixel.gif",
		"spacer.gif",
		"list-manage.com/track/open",
		"sendgrid.net/wf/open",
		"mailgun.org/o/",
		"substack.com/o/",
		"beehiiv.com/o/",
		"convertkit-mail",
		"doubleclick.net"
	]

	func removeTrackingPixels(from html: String) -> String {
		guard let regex = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive]) else {
			return html
		}
		let ns = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
		guard !matches.isEmpty else {
			return html
		}

		let mutable = NSMutableString(string: html)
		for match in matches.reversed() {
			let tag = ns.substring(with: match.range)
			if isTrackingPixelTag(tag) {
				mutable.replaceCharacters(in: match.range, with: "")
			}
		}
		return mutable as String
	}

	func isTrackingPixelTag(_ tag: String) -> Bool {
		let lower = tag.lowercased()

		// Explicit hidden styles
		if lower.contains("display:none") || lower.contains("display: none") || lower.contains("visibility:hidden") || lower.contains("opacity:0") {
			return true
		}

		// Known tracking URL fragments
		if let src = attributeValue(named: "src", in: tag)?.lowercased() {
			if Self.trackerURLHints.contains(where: { src.contains($0) }) {
				return true
			}
		}

		// Tiny dimensions (<= 3px)
		if let widthStr = attributeValue(named: "width", in: tag),
		   let heightStr = attributeValue(named: "height", in: tag),
		   let w = parsePixelDimension(widthStr),
		   let h = parsePixelDimension(heightStr),
		   w <= 3 && h <= 3 {
			return true
		}

		return false
	}

	func parsePixelDimension(_ raw: String) -> Int? {
		let digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
			.replacingOccurrences(of: "px", with: "", options: .caseInsensitive)
		return Int(digits)
	}

	func rewriteCIDImages(in html: String, inlineMedia: [String: InlineEmailMedia]) -> String {
		guard let regex = try? NSRegularExpression(pattern: #"src\s*=\s*(["'])cid:([^"']+)\1"#, options: [.caseInsensitive]) else {
			return html
		}
		let ns = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
		guard !matches.isEmpty else {
			return html
		}

		let mutable = NSMutableString(string: html)
		for match in matches.reversed() {
			let quote = ns.substring(with: match.range(at: 1))
			let cid = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
			if let media = inlineMedia[cid], media.data.count <= maxInlineDataURIBytes {
				let base64 = media.data.base64EncodedString()
				let replacement = "src=\(quote)data:\(media.mimeType);base64,\(base64)\(quote)"
				mutable.replaceCharacters(in: match.range, with: replacement)
			}
		}
		return mutable as String
	}

	func stripFixedLayoutAttributes(in html: String) -> String {
		var result = html
		// Remove hardcoded bgcolor attributes that break Dark Mode
		result = replaceRegex(#"\s+bgcolor\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#, in: result, with: "")

		// Remove fixed pixel width attributes on tables/cells/divs so mobile viewports don't horizontally overflow
		guard let tagRegex = try? NSRegularExpression(pattern: #"<(table|td|th|tr|tbody|div)\b[^>]*>"#, options: [.caseInsensitive]) else {
			return result
		}
		let ns = result as NSString
		let matches = tagRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
		guard !matches.isEmpty else {
			return result
		}
		let mutable = NSMutableString(string: result)
		for match in matches.reversed() {
			let tag = ns.substring(with: match.range)
			let cleanedTag = replaceRegex(#"\s+(?:width|height)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#, in: tag, with: "")
			if cleanedTag != tag {
				mutable.replaceCharacters(in: match.range, with: cleanedTag)
			}
		}
		return mutable as String
	}

	func sanitizeInlineStyles(in html: String) -> String {
		guard let regex = try? NSRegularExpression(pattern: #"\bstyle\s*=\s*(["'])([^"']*)\1"#, options: [.caseInsensitive]) else {
			return html
		}
		let ns = html as NSString
		let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
		guard !matches.isEmpty else {
			return html
		}

		let blockedProperties: Set<String> = [
			"width",
			"min-width",
			"max-width"
		]

		let mutable = NSMutableString(string: html)
		for match in matches.reversed() {
			let quote = ns.substring(with: match.range(at: 1))
			let rawStyle = ns.substring(with: match.range(at: 2))

			let keptDeclarations = rawStyle
				.split(separator: ";")
				.compactMap { part -> String? in
					let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
					guard let colon = trimmed.firstIndex(of: ":") else {
						return nil
					}
					let prop = trimmed[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
					if blockedProperties.contains(prop) {
						return nil
					}
					return trimmed
				}

			if keptDeclarations.isEmpty {
				mutable.replaceCharacters(in: match.range, with: "")
			} else {
				let replacement = "style=\(quote)\(keptDeclarations.joined(separator: "; "))\(quote)"
				mutable.replaceCharacters(in: match.range, with: replacement)
			}
		}
		return mutable as String
	}

	func plainTextToHTML(_ text: String) -> String {
		let escaped = text
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
		let normalized = escaped.replacingOccurrences(of: "\r\n", with: "\n")
		let paragraphs = normalized
			.components(separatedBy: "\n\n")
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
			.map { paragraph in
				let withBreaks = paragraph.replacingOccurrences(of: "\n", with: "<br/>")
				return "<p>\(withBreaks)</p>"
			}
		return paragraphs.joined(separator: "\n")
	}

	func attributeValue(named name: String, in tag: String) -> String? {
		let pattern = #"(?<![A-Za-z0-9_:\-])"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let ns = tag as NSString
		guard let match = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else {
			return nil
		}
		for idx in 1..<match.numberOfRanges {
			let range = match.range(at: idx)
			if range.location != NSNotFound {
				return ns.substring(with: range)
			}
		}
		return nil
	}

	func firstCapture(pattern: String, in text: String) -> String? {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let ns = text as NSString
		guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
			  match.numberOfRanges > 1,
			  match.range(at: 1).location != NSNotFound else {
			return nil
		}
		return ns.substring(with: match.range(at: 1))
	}

	func replaceRegex(_ pattern: String, in text: String, with replacement: String) -> String {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return text
		}
		return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: replacement)
	}
}
