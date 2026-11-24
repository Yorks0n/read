//
//  IMAPClient.swift
//  EmailImporter
//

import Foundation
import Network
import Synchronization
import Articles
import RSParser

/// Low-level line/byte transport abstraction allowing `IMAPClient` to run over TLS `NWConnection`
/// in production and over deterministic in-memory streams in unit tests.
public protocol IMAPTransport: Sendable {
	func connect() async throws
	func send(_ data: Data) async throws
	func receiveChunk() async throws -> Data
	func close() async
}

/// Native Apple `Network.framework` TLS transport for IMAP (imaps://host:993).
public actor NetworkIMAPTransport: IMAPTransport {
	private let host: String
	private let port: UInt16
	private var connection: NWConnection?
	private let queue = DispatchQueue(label: "com.netnewswire.imap.transport")

	public init(host: String, port: UInt16 = 993) {
		self.host = host
		self.port = port
	}

	public func connect() async throws {
		guard let nwPort = NWEndpoint.Port(rawValue: port) else {
			throw EmailImportError.invalidConfiguration("Invalid port \(port)")
		}
		let tlsOptions = NWProtocolTLS.Options()
		let params = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
		let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
		self.connection = conn

		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			let resumed = Mutex(false)
			conn.stateUpdateHandler = { state in
				let shouldResume: Bool
				switch state {
				case .ready, .failed, .cancelled:
					shouldResume = resumed.withLock { flag in
						if flag {
							return false
						}
						flag = true
						return true
					}
				default:
					shouldResume = false
				}
				guard shouldResume else {
					return
				}
				conn.stateUpdateHandler = nil
				switch state {
				case .ready:
					continuation.resume()
				case .failed(let error):
					continuation.resume(throwing: EmailImportError.connectionFailed(error.localizedDescription))
				case .cancelled:
					continuation.resume(throwing: EmailImportError.connectionFailed("Connection cancelled."))
				default:
					break
				}
			}
			conn.start(queue: queue)
		}
	}

	public func send(_ data: Data) async throws {
		guard let connection else {
			throw EmailImportError.connectionFailed("Not connected.")
		}
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			connection.send(content: data, completion: .contentProcessed { error in
				if let error {
					continuation.resume(throwing: EmailImportError.connectionFailed(error.localizedDescription))
				} else {
					continuation.resume()
				}
			})
		}
	}

	public func receiveChunk() async throws -> Data {
		guard let connection else {
			throw EmailImportError.connectionFailed("Not connected.")
		}
		return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
			connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { content, _, isComplete, error in
				if let error {
					continuation.resume(throwing: EmailImportError.connectionFailed(error.localizedDescription))
					return
				}
				if let content, !content.isEmpty {
					continuation.resume(returning: content)
					return
				}
				if isComplete {
					continuation.resume(returning: Data())
					return
				}
				continuation.resume(throwing: EmailImportError.connectionFailed("Unexpected empty IMAP read."))
			}
		}
	}

	public func close() async {
		connection?.cancel()
		connection = nil
	}
}

public struct IMAPMailboxSelection: Equatable, Sendable {
	public let name: String
	public let uidValidity: UInt32
	public let messageCount: Int
}

public struct IMAPFetchedMessage: Equatable, Sendable {
	public let uid: UInt32
	public let rawRFC822: Data
}

public struct IMAPSyncResult: Sendable {
	public let items: Set<ParsedItem>
	public let cursor: IMAPSyncCursor
	public let fetchedCount: Int
}

/// Focused, spec-compliant IMAP4rev1 client tailored for Gmail newsletter ingestion.
public actor IMAPClient {
	private let transport: any IMAPTransport
	private var buffer = Data()
	private var tagCounter = 0

	public init(host: String, port: UInt16 = 993) {
		self.transport = NetworkIMAPTransport(host: host, port: port)
	}

	public init(transport: any IMAPTransport) {
		self.transport = transport
	}

	public func connect() async throws {
		try await transport.connect()
		let greeting = try await readLine()
		guard greeting.uppercased().hasPrefix("* OK") || greeting.uppercased().hasPrefix("* PREAUTH") else {
			throw EmailImportError.protocolError("Unexpected IMAP greeting: \(greeting)")
		}
	}

	public func login(username: String, password: String) async throws {
		let command = "LOGIN \(Self.imapQuoted(username)) \(Self.imapQuoted(password))"
		let response = try await sendCommand(command)
		guard response.status == .ok else {
			throw EmailImportError.authenticationFailed(response.statusLine)
		}
	}

	public func listMailboxes() async throws -> [String] {
		let response = try await sendCommand(#"LIST "" "*""#)
		guard response.status == .ok else {
			throw EmailImportError.protocolError("LIST failed: \(response.statusLine)")
		}
		var mailboxes = [String]()
		for line in response.untaggedLines {
			if let name = Self.parseListMailboxName(line) {
				mailboxes.append(name)
			}
		}
		return mailboxes
	}

	public func selectMailbox(_ mailbox: String, readOnly: Bool = true) async throws -> IMAPMailboxSelection {
		let verb = readOnly ? "EXAMINE" : "SELECT"
		let response = try await sendCommand("\(verb) \(Self.imapQuoted(mailbox))")
		guard response.status == .ok else {
			throw EmailImportError.protocolError("\(verb) \(mailbox) failed: \(response.statusLine)")
		}

		var uidValidity: UInt32 = 0
		var exists = 0
		for line in response.untaggedLines {
			if let parsed = Self.firstUInt32(pattern: #"UIDVALIDITY\s+(\d+)"#, in: line) {
				uidValidity = parsed
			}
			if let parsed = Self.firstInt(pattern: #"^\*\s+(\d+)\s+EXISTS\b"#, in: line) {
				exists = parsed
			}
		}

		return IMAPMailboxSelection(name: mailbox, uidValidity: uidValidity, messageCount: exists)
	}

	/// Searches for message UIDs strictly greater than `lastUID`, optionally filtered by recipient address and/or date.
	public func searchNewUIDs(after lastUID: UInt32, recipientFilter: String?, since: Date?) async throws -> [UInt32] {
		var criteria = [String]()
		if lastUID > 0 {
			criteria.append("UID \(lastUID + 1):*")
		}
		if let since {
			criteria.append("SINCE \(Self.imapDateString(since))")
		}
		if let filter = recipientFilter?.trimmingCharacters(in: .whitespacesAndNewlines), !filter.isEmpty {
			let quoted = Self.imapQuoted(filter)
			criteria.append("OR TO \(quoted) HEADER Delivered-To \(quoted)")
		}
		if criteria.isEmpty {
			criteria.append("ALL")
		}

		let response = try await sendCommand("UID SEARCH \(criteria.joined(separator: " "))")
		guard response.status == .ok else {
			throw EmailImportError.protocolError("UID SEARCH failed: \(response.statusLine)")
		}

		var uids = [UInt32]()
		for line in response.untaggedLines {
			guard line.uppercased().hasPrefix("* SEARCH") else {
				continue
			}
			let tokens = line.dropFirst("* SEARCH".count).split(whereSeparator: \.isWhitespace)
			for token in tokens {
				if let uid = UInt32(token), uid > lastUID {
					uids.append(uid)
				}
			}
		}
		return uids.sorted()
	}

	/// Fetches raw RFC 822 bodies for the requested UIDs using `BODY.PEEK[]` (or `BODY[]` when `markAsRead` is true).
	public func fetchMessages(uids: [UInt32], markAsRead: Bool = false) async throws -> [IMAPFetchedMessage] {
		guard !uids.isEmpty else {
			return []
		}
		let bodySpec = markAsRead ? "BODY[]" : "BODY.PEEK[]"
		var fetched = [IMAPFetchedMessage]()

		// Fetch in modest batches so responses stay memory-bounded on iOS
		let batchSize = 10
		var index = 0
		while index < uids.count {
			let end = min(index + batchSize, uids.count)
			let batch = Array(uids[index..<end])
			let uidSet = batch.map(String.init).joined(separator: ",")
			let response = try await sendCommand("UID FETCH \(uidSet) (UID \(bodySpec))")
			guard response.status == .ok else {
				throw EmailImportError.protocolError("UID FETCH failed: \(response.statusLine)")
			}

			for item in response.fetchedBodies {
				fetched.append(item)
			}
			index = end
		}

		return fetched.sorted { $0.uid < $1.uid }
	}

	public func logout() async {
		_ = try? await sendCommand("LOGOUT")
		await transport.close()
	}
}

// MARK: - IMAP Wire Framing

private extension IMAPClient {

	enum TaggedStatus {
		case ok
		case no
		case bad
	}

	struct CommandResponse {
		let status: TaggedStatus
		let statusLine: String
		let untaggedLines: [String]
		let fetchedBodies: [IMAPFetchedMessage]
	}

	func nextTag() -> String {
		tagCounter += 1
		return String(format: "A%04d", tagCounter)
	}

	func sendCommand(_ command: String) async throws -> CommandResponse {
		let tag = nextTag()
		let wire = "\(tag) \(command)\r\n"
		try await transport.send(Data(wire.utf8))

		var untaggedLines = [String]()
		var fetchedBodies = [IMAPFetchedMessage]()

		while true {
			let line = try await readLine()

			if line.hasPrefix("\(tag) ") {
				let rest = String(line.dropFirst(tag.count + 1))
				let upper = rest.uppercased()
				if upper.hasPrefix("OK") {
					return CommandResponse(status: .ok, statusLine: rest, untaggedLines: untaggedLines, fetchedBodies: fetchedBodies)
				} else if upper.hasPrefix("NO") {
					return CommandResponse(status: .no, statusLine: rest, untaggedLines: untaggedLines, fetchedBodies: fetchedBodies)
				} else {
					return CommandResponse(status: .bad, statusLine: rest, untaggedLines: untaggedLines, fetchedBodies: fetchedBodies)
				}
			}

			// Handle IMAP literal framing `{byteCount}` at end of line (e.g. `* 1 FETCH (UID 42 BODY[] {1234}`)
			if let literalSize = Self.trailingLiteralByteCount(in: line) {
				let literalData = try await readExactBytes(literalSize)
				let tailLine = try await readLine() // Closing `)` or remaining attributes
				let combinedHeader = "\(line) \(tailLine)"
				untaggedLines.append(combinedHeader)

				if let uid = Self.firstUInt32(pattern: #"\bUID\s+(\d+)"#, in: combinedHeader) {
					fetchedBodies.append(IMAPFetchedMessage(uid: uid, rawRFC822: literalData))
				}
			} else {
				untaggedLines.append(line)
			}
		}
	}

	func readLine() async throws -> String {
		let crlf = Data([0x0D, 0x0A])
		let lf = Data([0x0A])

		while true {
			if let range = buffer.range(of: crlf) {
				let lineData = buffer.subdata(in: 0..<range.lowerBound)
				buffer.removeSubrange(0..<range.upperBound)
				return String(decoding: lineData, as: UTF8.self)
			}
			if let range = buffer.range(of: lf) {
				let lineData = buffer.subdata(in: 0..<range.lowerBound)
				buffer.removeSubrange(0..<range.upperBound)
				return String(decoding: lineData, as: UTF8.self)
			}

			let chunk = try await transport.receiveChunk()
			if chunk.isEmpty {
				throw EmailImportError.connectionFailed("IMAP connection closed unexpectedly.")
			}
			buffer.append(chunk)
		}
	}

	func readExactBytes(_ count: Int) async throws -> Data {
		while buffer.count < count {
			let chunk = try await transport.receiveChunk()
			if chunk.isEmpty {
				throw EmailImportError.connectionFailed("IMAP connection closed while reading literal.")
			}
			buffer.append(chunk)
		}
		let result = buffer.subdata(in: 0..<count)
		buffer.removeSubrange(0..<count)
		return result
	}

	static func imapQuoted(_ value: String) -> String {
		let escaped = value
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "\"", with: "\\\"")
		return "\"\(escaped)\""
	}

	static func trailingLiteralByteCount(in line: String) -> Int? {
		guard line.hasSuffix("}"), let openBrace = line.lastIndex(of: "{") else {
			return nil
		}
		let numberStr = line[line.index(after: openBrace)..<line.index(before: line.endIndex)]
		return Int(numberStr)
	}

	static func firstUInt32(pattern: String, in text: String) -> UInt32? {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let ns = text as NSString
		guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
			  match.numberOfRanges > 1 else {
			return nil
		}
		return UInt32(ns.substring(with: match.range(at: 1)))
	}

	static func firstInt(pattern: String, in text: String) -> Int? {
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
			return nil
		}
		let ns = text as NSString
		guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
			  match.numberOfRanges > 1 else {
			return nil
		}
		return Int(ns.substring(with: match.range(at: 1)))
	}

	static func parseListMailboxName(_ line: String) -> String? {
		// Example: `* LIST (\HasNoChildren) "/" "Newsletters"`
		guard line.uppercased().hasPrefix("* LIST ") else {
			return nil
		}
		if line.hasSuffix("\"") {
			let withoutLast = line.dropLast()
			if let quoteStart = withoutLast.lastIndex(of: "\"") {
				return String(withoutLast[withoutLast.index(after: quoteStart)...])
			}
		}
		return line.split(separator: " ").last.map(String.init)
	}

	static func imapDateString(_ date: Date) -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		formatter.dateFormat = "dd-MMM-yyyy"
		return formatter.string(from: date)
	}
}

// MARK: - High-Level Newsletter Sync Service

public struct IMAPNewsletterSyncService: Sendable {
	private let mimeParser: MIMEParser
	private let htmlCleaner: NewsletterHTMLCleaner

	public init(
		mimeParser: MIMEParser = MIMEParser(),
		htmlCleaner: NewsletterHTMLCleaner = NewsletterHTMLCleaner()
	) {
		self.mimeParser = mimeParser
		self.htmlCleaner = htmlCleaner
	}

	/// Tests credentials against the IMAP server and returns available mailbox/label names.
	public func testConnection(config: IMAPNewsletterConfig, password: String) async throws -> [String] {
		let sanitizedConfig = Self.sanitized(config)
		let sanitizedPassword = IMAPInputSanitizer.sanitizeAppPassword(password)
		try validate(config: sanitizedConfig, password: sanitizedPassword)
		let client = IMAPClient(host: sanitizedConfig.host, port: sanitizedConfig.port)
		try await client.connect()
		do {
			try await client.login(username: sanitizedConfig.username, password: sanitizedPassword)
			let mailboxes = try await client.listMailboxes()
			await client.logout()
			return mailboxes
		} catch {
			await client.logout()
			throw error
		}
	}

	/// Pulls incremental newsletter emails from Gmail (or any IMAP server) strictly within `config.initialSyncDays`,
	/// converting them into `ParsedItem`s. Never deletes or expunges emails on the server.
	public func sync(
		config: IMAPNewsletterConfig,
		password: String,
		cursor: IMAPSyncCursor?,
		feedURL: String = SyntheticFeedIdentifier.defaultNewsletterFeedURL,
		transport: (any IMAPTransport)? = nil,
		referenceDate: Date = Date()
	) async throws -> IMAPSyncResult {
		let sanitizedConfig = Self.sanitized(config)
		let sanitizedPassword = IMAPInputSanitizer.sanitizeAppPassword(password)
		try validate(config: sanitizedConfig, password: sanitizedPassword)

		let client: IMAPClient
		if let transport {
			client = IMAPClient(transport: transport)
		} else {
			client = IMAPClient(host: sanitizedConfig.host, port: sanitizedConfig.port)
		}

		try await client.connect()
		do {
			try await client.login(username: sanitizedConfig.username, password: sanitizedPassword)
			let selection = try await client.selectMailbox(sanitizedConfig.mailbox, readOnly: !sanitizedConfig.markAsReadOnServer)

			let effectiveLastUID: UInt32
			if let cursor, cursor.uidValidity == selection.uidValidity {
				effectiveLastUID = cursor.lastSyncedUID
			} else {
				effectiveLastUID = 0
			}

			// Always enforce the selected sync window on both initial and incremental syncs
			// so older emails moved into the mailbox/label outside the period are never imported.
			let syncWindowDays = max(sanitizedConfig.initialSyncDays, 1)
			let sinceDate = Calendar.current.date(byAdding: .day, value: -syncWindowDays, to: referenceDate) ?? referenceDate

			let matchedUIDs = try await client.searchNewUIDs(
				after: effectiveLastUID,
				recipientFilter: sanitizedConfig.recipientFilter,
				since: sinceDate
			)

			// Keep most recent messages if search returns more than maxMessagesPerSync
			let limitedUIDs = matchedUIDs.count > sanitizedConfig.maxMessagesPerSync
				? Array(matchedUIDs.suffix(sanitizedConfig.maxMessagesPerSync))
				: matchedUIDs

			let fetched = try await client.fetchMessages(uids: limitedUIDs, markAsRead: sanitizedConfig.markAsReadOnServer)
			await client.logout()

			var items = Set<ParsedItem>()
			var highestUID = effectiveLastUID
			for msg in fetched {
				if msg.uid > highestUID {
					highestUID = msg.uid
				}
				if let parsed = try? mimeParser.parse(rawData: msg.rawRFC822) {
					// Client-side period check in addition to server-side IMAP SINCE.
					if let messageDate = parsed.date, messageDate < sinceDate {
						continue
					}
					items.insert(parsed.toParsedItem(feedURL: feedURL, cleaner: htmlCleaner))
				}
			}

			let updatedCursor = IMAPSyncCursor(uidValidity: selection.uidValidity, lastSyncedUID: highestUID)
			return IMAPSyncResult(items: items, cursor: updatedCursor, fetchedCount: fetched.count)
		} catch {
			await client.logout()
			throw error
		}
	}

	/// Parses a local `.eml` file directly into a NetNewsWire `ParsedItem`.
	public func importEMLFile(at fileURL: URL, feedURL: String = SyntheticFeedIdentifier.defaultNewsletterFeedURL) throws -> ParsedItem {
		let data = try Data(contentsOf: fileURL)
		let parsed = try mimeParser.parse(rawData: data)
		return parsed.toParsedItem(feedURL: feedURL, cleaner: htmlCleaner)
	}

	private static func sanitized(_ config: IMAPNewsletterConfig) -> IMAPNewsletterConfig {
		var copy = config
		copy.host = IMAPInputSanitizer.sanitizeHost(config.host)
		copy.username = IMAPInputSanitizer.sanitizeEmailAddress(config.username)
		if let filter = config.recipientFilter {
			let cleanedFilter = IMAPInputSanitizer.sanitizeEmailAddress(filter)
			copy.recipientFilter = cleanedFilter.isEmpty ? nil : cleanedFilter
		}
		let trimmedMailbox = config.mailbox.trimmingCharacters(in: .whitespacesAndNewlines)
		copy.mailbox = trimmedMailbox.isEmpty ? "INBOX" : trimmedMailbox
		return copy
	}

	private func validate(config: IMAPNewsletterConfig, password: String) throws {
		guard !config.host.isEmpty else {
			throw EmailImportError.invalidConfiguration("IMAP host is empty.")
		}
		guard !config.username.isEmpty else {
			throw EmailImportError.invalidConfiguration("IMAP username is empty.")
		}
		guard !password.isEmpty else {
			throw EmailImportError.invalidConfiguration("IMAP password is empty.")
		}
	}
}
