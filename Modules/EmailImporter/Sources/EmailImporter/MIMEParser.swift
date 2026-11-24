//
//  MIMEParser.swift
//  EmailImporter
//

import Foundation
import CryptoKit
import Articles
import RSParser

public struct InlineEmailMedia: Equatable, Sendable {
	public let contentID: String
	public let mimeType: String
	public let data: Data

	public init(contentID: String, mimeType: String, data: Data) {
		self.contentID = contentID
		self.mimeType = mimeType
		self.data = data
	}
}

public struct ParsedEmailMessage: Equatable, Sendable {
	public let messageID: String
	public let subject: String
	public let senderName: String?
	public let senderEmail: String?
	public let recipients: [String]
	public let date: Date?
	public let htmlBody: String?
	public let plainTextBody: String?
	public let inlineMedia: [String: InlineEmailMedia]
	public let viewInBrowserURL: String?
	public let unsubscribeURL: String?

	public init(
		messageID: String,
		subject: String,
		senderName: String?,
		senderEmail: String?,
		recipients: [String],
		date: Date?,
		htmlBody: String?,
		plainTextBody: String?,
		inlineMedia: [String: InlineEmailMedia],
		viewInBrowserURL: String? = nil,
		unsubscribeURL: String? = nil
	) {
		self.messageID = messageID
		self.subject = subject
		self.senderName = senderName
		self.senderEmail = senderEmail
		self.recipients = recipients
		self.date = date
		self.htmlBody = htmlBody
		self.plainTextBody = plainTextBody
		self.inlineMedia = inlineMedia
		self.viewInBrowserURL = viewInBrowserURL
		self.unsubscribeURL = unsubscribeURL
	}

	/// Converts this parsed email into a NetNewsWire `ParsedItem` targeting the unified Newsletters feed.
	public func toParsedItem(
		feedURL: String = SyntheticFeedIdentifier.defaultNewsletterFeedURL,
		cleaner: NewsletterHTMLCleaner = NewsletterHTMLCleaner()
	) -> ParsedItem {
		let cleanedHTML = cleaner.clean(message: self)
		let plainSummarySource = plainTextBody ?? NewsletterHTMLCleaner.stripTags(cleanedHTML)
		let summary = plainSummarySource.isEmpty ? nil : String(plainSummarySource.prefix(240))

		let authors: Set<ParsedAuthor>?
		if senderName != nil || senderEmail != nil {
			let displayName = (senderName?.isEmpty == false ? senderName : nil) ?? senderEmail
			authors = Set([ParsedAuthor(name: displayName, url: nil, avatarURL: nil, emailAddress: senderEmail)])
		} else {
			authors = nil
		}

		return ParsedItem(
			syncServiceID: nil,
			uniqueID: messageID,
			feedURL: feedURL,
			url: viewInBrowserURL,
			externalURL: viewInBrowserURL,
			title: subject.isEmpty ? "(No Subject)" : subject,
			language: nil,
			contentHTML: cleanedHTML,
			contentText: plainTextBody,
			markdown: nil,
			summary: summary,
			imageURL: nil,
			thumbnailURL: nil,
			bannerImageURL: nil,
			datePublished: date ?? Date(),
			dateModified: nil,
			authors: authors,
			tags: nil,
			attachments: nil
		)
	}
}

/// Pure-Swift RFC 5322 & MIME email parser supporting multipart trees, RFC 2047 headers,
/// base64/quoted-printable decoding, international charsets, and `cid:` inline images.
public struct MIMEParser: Sendable {

	public init() {}

	public func parse(rawData: Data) throws -> ParsedEmailMessage {
		guard !rawData.isEmpty else {
			throw EmailImportError.invalidMIME("Empty email payload.")
		}

		let (headerData, bodyData) = splitHeadersAndBody(rawData)
		let headerString = String(data: headerData, encoding: .utf8)
			?? String(data: headerData, encoding: .isoLatin1)
			?? ""
		let headers = parseHeaders(headerString)

		let subject = Self.decodeRFC2047(headers["subject"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		let (senderName, senderEmail) = parseAddress(headers["from"] ?? "")
		let recipients = extractRecipients(headers: headers)
		let date = headers["date"].flatMap(Self.parseRFC2822Date)
		let unsubscribeURL = extractHTTPURL(from: headers["list-unsubscribe"])

		var collectedHTML: String?
		var collectedPlain: String?
		var inlineMedia = [String: InlineEmailMedia]()

		let contentTypeHeader = headers["content-type"] ?? "text/plain; charset=utf-8"
		let transferEncoding = (headers["content-transfer-encoding"] ?? "7bit").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

		parseEntity(
			contentTypeHeader: contentTypeHeader,
			transferEncoding: transferEncoding,
			contentIDHeader: headers["content-id"],
			dispositionHeader: headers["content-disposition"],
			bodyData: bodyData,
			htmlOut: &collectedHTML,
			plainOut: &collectedPlain,
			inlineMediaOut: &inlineMedia
		)

		let normalizedMessageID = normalizeMessageID(
			rawHeader: headers["message-id"],
			sender: senderEmail ?? senderName ?? "",
			subject: subject,
			date: headers["date"] ?? ""
		)

		return ParsedEmailMessage(
			messageID: normalizedMessageID,
			subject: subject,
			senderName: senderName,
			senderEmail: senderEmail,
			recipients: recipients,
			date: date,
			htmlBody: collectedHTML,
			plainTextBody: collectedPlain,
			inlineMedia: inlineMedia,
			viewInBrowserURL: nil,
			unsubscribeURL: unsubscribeURL
		)
	}
}

// MARK: - Entity & Multipart Parsing

private extension MIMEParser {

	func splitHeadersAndBody(_ data: Data) -> (Data, Data) {
		let crlfSplit = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
		let lfSplit = Data([0x0A, 0x0A]) // \n\n

		let crlfRange = data.range(of: crlfSplit)
		let lfRange = data.range(of: lfSplit)

		if let crlfRange, (lfRange == nil || crlfRange.lowerBound <= lfRange!.lowerBound) {
			return (data.subdata(in: 0..<crlfRange.lowerBound), data.subdata(in: crlfRange.upperBound..<data.count))
		}
		if let lfRange {
			return (data.subdata(in: 0..<lfRange.lowerBound), data.subdata(in: lfRange.upperBound..<data.count))
		}
		return (data, Data())
	}

	func parseHeaders(_ raw: String) -> [String: String] {
		let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
		let lines = normalized.components(separatedBy: "\n")

		var unfolded = [String]()
		for line in lines {
			if (line.hasPrefix(" ") || line.hasPrefix("\t")), !unfolded.isEmpty {
				unfolded[unfolded.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
			} else if !line.isEmpty {
				unfolded.append(line)
			}
		}

		var headers = [String: String]()
		for line in unfolded {
			guard let colon = line.firstIndex(of: ":") else {
				continue
			}
			let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
			let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
			if let existing = headers[key] {
				headers[key] = existing + ", " + value
			} else {
				headers[key] = value
			}
		}
		return headers
	}

	func parseEntity(
		contentTypeHeader: String,
		transferEncoding: String,
		contentIDHeader: String?,
		dispositionHeader: String?,
		bodyData: Data,
		htmlOut: inout String?,
		plainOut: inout String?,
		inlineMediaOut: inout [String: InlineEmailMedia]
	) {
		let (mimeType, params) = parseContentType(contentTypeHeader)

		if mimeType.hasPrefix("multipart/"), let boundary = params["boundary"], !boundary.isEmpty {
			let parts = splitMultipartBody(bodyData, boundary: boundary)
			for partData in parts {
				let (partHeaderData, partBodyData) = splitHeadersAndBody(partData)
				let partHeaderString = String(data: partHeaderData, encoding: .utf8)
					?? String(data: partHeaderData, encoding: .isoLatin1)
					?? ""
				let partHeaders = parseHeaders(partHeaderString)
				let partCT = partHeaders["content-type"] ?? "text/plain; charset=utf-8"
				let partTE = (partHeaders["content-transfer-encoding"] ?? "7bit").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

				parseEntity(
					contentTypeHeader: partCT,
					transferEncoding: partTE,
					contentIDHeader: partHeaders["content-id"],
					dispositionHeader: partHeaders["content-disposition"],
					bodyData: partBodyData,
					htmlOut: &htmlOut,
					plainOut: &plainOut,
					inlineMediaOut: &inlineMediaOut
				)
			}
			return
		}

		let decodedData = decodeTransferEncoding(bodyData, encoding: transferEncoding)
		let isAttachment = dispositionHeader?.lowercased().hasPrefix("attachment") == true

		if let rawCID = contentIDHeader, mimeType.hasPrefix("image/") {
			let cid = rawCID.trimmingCharacters(in: CharacterSet(charactersIn: "<> \t\r\n"))
			if !cid.isEmpty {
				inlineMediaOut[cid] = InlineEmailMedia(contentID: cid, mimeType: mimeType, data: decodedData)
			}
			return
		}

		guard !isAttachment else {
			return
		}

		let charset = params["charset"]
		if mimeType == "text/html" {
			let text = Self.decodeText(decodedData, charsetName: charset)
			if htmlOut == nil || text.count > (htmlOut?.count ?? 0) {
				htmlOut = text
			}
		} else if mimeType == "text/plain" {
			let text = Self.decodeText(decodedData, charsetName: charset)
			if plainOut == nil || text.count > (plainOut?.count ?? 0) {
				plainOut = text
			}
		}
	}

	func parseContentType(_ header: String) -> (String, [String: String]) {
		let segments = header.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
		let mimeType = (segments.first ?? "text/plain").lowercased()
		var params = [String: String]()
		for segment in segments.dropFirst() {
			guard let eq = segment.firstIndex(of: "=") else {
				continue
			}
			let key = segment[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
			var value = segment[segment.index(after: eq)...].trimmingCharacters(in: .whitespaces)
			if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
				value = String(value.dropFirst().dropLast())
			}
			params[key] = value
		}
		return (mimeType, params)
	}

	func splitMultipartBody(_ data: Data, boundary: String) -> [Data] {
		guard let delimiter = "--\(boundary)".data(using: .utf8), !delimiter.isEmpty else {
			return []
		}
		var parts = [Data]()
		var searchStart = data.startIndex

		var ranges = [Range<Data.Index>]()
		while searchStart < data.endIndex,
			  let found = data.range(of: delimiter, options: [], in: searchStart..<data.endIndex) {
			ranges.append(found)
			searchStart = found.upperBound
		}

		guard ranges.count >= 2 else {
			return []
		}

		for i in 0..<(ranges.count - 1) {
			var partStart = ranges[i].upperBound
			let partEnd = ranges[i + 1].lowerBound

			// Skip closing boundary "--"
			if partStart + 2 <= data.endIndex,
			   data[partStart] == 0x2D,
			   data[partStart + 1] == 0x2D {
				break
			}

			// Skip leading CRLF or LF after boundary line
			if partStart + 2 <= partEnd, data[partStart] == 0x0D, data[partStart + 1] == 0x0A {
				partStart += 2
			} else if partStart + 1 <= partEnd, data[partStart] == 0x0A {
				partStart += 1
			}

			var trimmedEnd = partEnd
			if trimmedEnd >= partStart + 2, data[trimmedEnd - 2] == 0x0D, data[trimmedEnd - 1] == 0x0A {
				trimmedEnd -= 2
			} else if trimmedEnd >= partStart + 1, data[trimmedEnd - 1] == 0x0A {
				trimmedEnd -= 1
			}

			if partStart < trimmedEnd {
				parts.append(data.subdata(in: partStart..<trimmedEnd))
			}
		}

		return parts
	}

	func decodeTransferEncoding(_ data: Data, encoding: String) -> Data {
		switch encoding {
		case "base64":
			let cleaned = String(decoding: data, as: UTF8.self)
				.components(separatedBy: .whitespacesAndNewlines)
				.joined()
			return Data(base64Encoded: cleaned) ?? data
		case "quoted-printable":
			return Self.decodeQuotedPrintable(data)
		default:
			return data
		}
	}

	func parseAddress(_ raw: String) -> (name: String?, email: String?) {
		let decoded = Self.decodeRFC2047(raw).trimmingCharacters(in: .whitespacesAndNewlines)
		guard !decoded.isEmpty else {
			return (nil, nil)
		}
		if let lt = decoded.firstIndex(of: "<"), let gt = decoded.firstIndex(of: ">"), lt < gt {
			let email = String(decoded[decoded.index(after: lt)..<gt]).trimmingCharacters(in: .whitespacesAndNewlines)
			var name = String(decoded[..<lt]).trimmingCharacters(in: .whitespacesAndNewlines)
			if name.hasPrefix("\"") && name.hasSuffix("\"") && name.count >= 2 {
				name = String(name.dropFirst().dropLast())
			}
			return (name.isEmpty ? nil : name, email.isEmpty ? nil : email)
		}
		if decoded.contains("@") {
			return (nil, decoded)
		}
		return (decoded, nil)
	}

	func extractRecipients(headers: [String: String]) -> [String] {
		var result = [String]()
		for key in ["to", "delivered-to", "x-original-to"] {
			if let raw = headers[key], !raw.isEmpty {
				let parts = raw.split(separator: ",").map { String($0) }
				for part in parts {
					if let email = parseAddress(part).email {
						result.append(email.lowercased())
					}
				}
			}
		}
		return Array(Set(result)).sorted()
	}

	func extractHTTPURL(from header: String?) -> String? {
		guard let header else {
			return nil
		}
		guard let regex = try? NSRegularExpression(pattern: #"<(https?://[^>]+)>"#, options: [.caseInsensitive]) else {
			return nil
		}
		let ns = header as NSString
		guard let match = regex.firstMatch(in: header, range: NSRange(location: 0, length: ns.length)),
			  match.numberOfRanges > 1 else {
			return nil
		}
		return ns.substring(with: match.range(at: 1))
	}

	func normalizeMessageID(rawHeader: String?, sender: String, subject: String, date: String) -> String {
		if let rawHeader {
			let trimmed = rawHeader.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmed.isEmpty {
				return trimmed
			}
		}
		let fallbackSeed = "\(sender)|\(subject)|\(date)"
		let digest = SHA256.hash(data: Data(fallbackSeed.utf8))
		let hex = digest.map { String(format: "%02x", $0) }.joined()
		return "sha256:\(hex)"
	}
}

// MARK: - Encoding & Date Helpers

public extension MIMEParser {

	/// Decodes RFC 2047 encoded words such as `=?UTF-8?B?...?=` and `=?UTF-8?Q?...?=`.
	static func decodeRFC2047(_ input: String) -> String {
		guard input.contains("=?") else {
			return input
		}

		// Per RFC 2047 §6.2, linear whitespace between adjacent encoded-words is ignored.
		var collapsed = input
		if let betweenRegex = try? NSRegularExpression(pattern: #"\?=\s+=\?"#, options: []) {
			collapsed = betweenRegex.stringByReplacingMatches(
				in: collapsed,
				range: NSRange(location: 0, length: (collapsed as NSString).length),
				withTemplate: "?==?"
			)
		}

		guard let regex = try? NSRegularExpression(pattern: #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#, options: []) else {
			return collapsed
		}
		let ns = collapsed as NSString
		let matches = regex.matches(in: collapsed, range: NSRange(location: 0, length: ns.length))
		guard !matches.isEmpty else {
			return collapsed
		}

		let result = NSMutableString(string: collapsed)
		for match in matches.reversed() {
			let charset = ns.substring(with: match.range(at: 1))
			let encoding = ns.substring(with: match.range(at: 2)).uppercased()
			let encodedText = ns.substring(with: match.range(at: 3))

			let decodedBytes: Data?
			if encoding == "B" {
				decodedBytes = Data(base64Encoded: encodedText)
			} else {
				let spacesRestored = encodedText.replacingOccurrences(of: "_", with: " ")
				decodedBytes = decodeQuotedPrintable(Data(spacesRestored.utf8))
			}

			if let decodedBytes {
				let text = decodeText(decodedBytes, charsetName: charset)
				result.replaceCharacters(in: match.range, with: text)
			}
		}
		return result as String
	}

	static func decodeQuotedPrintable(_ data: Data) -> Data {
		let bytes = [UInt8](data)
		var out = [UInt8]()
		out.reserveCapacity(bytes.count)

		var i = 0
		while i < bytes.count {
			let b = bytes[i]
			if b == 0x3D { // '='
				// Soft line break: =\r\n or =\n
				if i + 2 < bytes.count && bytes[i + 1] == 0x0D && bytes[i + 2] == 0x0A {
					i += 3
					continue
				}
				if i + 1 < bytes.count && bytes[i + 1] == 0x0A {
					i += 2
					continue
				}
				if i + 2 < bytes.count,
				   let hi = hexNibble(bytes[i + 1]),
				   let lo = hexNibble(bytes[i + 2]) {
					out.append((hi << 4) | lo)
					i += 3
					continue
				}
			}
			out.append(b)
			i += 1
		}
		return Data(out)
	}

	private static func hexNibble(_ byte: UInt8) -> UInt8? {
		switch byte {
		case 0x30...0x39: return byte - 0x30
		case 0x41...0x46: return byte - 0x41 + 10
		case 0x61...0x66: return byte - 0x61 + 10
		default: return nil
		}
	}

	static func decodeText(_ data: Data, charsetName: String?) -> String {
		if let charsetName, !charsetName.isEmpty {
			let cfEncoding = CFStringConvertIANACharSetNameToEncoding(charsetName as CFString)
			if cfEncoding != kCFStringEncodingInvalidId {
				let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
				if let s = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) {
					return s
				}
			}
		}
		if let utf8 = String(data: data, encoding: .utf8) {
			return utf8
		}
		let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
		if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
			return gb
		}
		return String(data: data, encoding: .isoLatin1) ?? ""
	}

	static func parseRFC2822Date(_ raw: String) -> Date? {
		// Strip trailing timezone comments such as "(UTC)" or "(PDT)"
		var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		if let paren = cleaned.firstIndex(of: "(") {
			cleaned = String(cleaned[..<paren]).trimmingCharacters(in: .whitespacesAndNewlines)
		}

		let formats = [
			"EEE, d MMM yyyy HH:mm:ss Z",
			"EEE, dd MMM yyyy HH:mm:ss Z",
			"d MMM yyyy HH:mm:ss Z",
			"EEE, d MMM yyyy HH:mm Z",
			"EEE, d MMM yyyy HH:mm:ss zzz",
			"d MMM yyyy HH:mm:ss zzz"
		]
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		for format in formats {
			formatter.dateFormat = format
			if let date = formatter.date(from: cleaned) {
				return date
			}
		}
		return nil
	}
}
