//
//  EmailImporterTests.swift
//  EmailImporterTests
//

import Foundation
import XCTest
import Articles
@testable import EmailImporter

final class EmailImporterTests: XCTestCase {

	func testMIMEParserDecodesRFC2047MultipartQuotedPrintableAndCIDImage() throws {
		let subjectB64 = Data("科技周刊 #42".utf8).base64EncodedString()
		let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="

		let rawEML = """
		From: =?UTF-8?B?\(Data("阮一峰周刊".utf8).base64EncodedString())?= <weekly@example.com>\r
		To: reader+sub@example.com\r
		Delivered-To: reader+sub@example.com\r
		Subject: =?UTF-8?B?\(subjectB64)?=\r
		Date: Mon, 23 Nov 2026 09:30:00 +0800\r
		Message-ID: <issue-42@weekly.example.com>\r
		MIME-Version: 1.0\r
		Content-Type: multipart/related; boundary="BOUND_OUTER"\r
		\r
		--BOUND_OUTER\r
		Content-Type: multipart/alternative; boundary="BOUND_INNER"\r
		\r
		--BOUND_INNER\r
		Content-Type: text/plain; charset=utf-8\r
		Content-Transfer-Encoding: quoted-printable\r
		\r
		Hello =E4=B8=96=E7=95=8C!\r
		--BOUND_INNER\r
		Content-Type: text/html; charset=utf-8\r
		Content-Transfer-Encoding: quoted-printable\r
		\r
		<html><body bgcolor=3D"#ffffff"><table width=3D"600" style=3D"width:600px; background-color:#fff; color:#000"><tr><td><p>Hello =E4=B8=96=E7=95=8C!</p><img src=3D"cid:hero01"/><img src=3D"https://track.substack.com/o/pixel" width=3D"1" height=3D"1"/></td></tr></table></body></html>\r
		--BOUND_INNER--\r
		--BOUND_OUTER\r
		Content-Type: image/png\r
		Content-ID: <hero01>\r
		Content-Transfer-Encoding: base64\r
		\r
		\(pngBase64)\r
		--BOUND_OUTER--\r
		"""

		let parser = MIMEParser()
		let message = try parser.parse(rawData: Data(rawEML.utf8))

		XCTAssertEqual(message.subject, "科技周刊 #42")
		XCTAssertEqual(message.senderName, "阮一峰周刊")
		XCTAssertEqual(message.senderEmail, "weekly@example.com")
		XCTAssertEqual(message.messageID, "<issue-42@weekly.example.com>")
		XCTAssertTrue(message.recipients.contains("reader+sub@example.com"))
		XCTAssertNotNil(message.date)
		XCTAssertNotNil(message.inlineMedia["hero01"])

		let parsedItem = message.toParsedItem()
		XCTAssertEqual(parsedItem.feedURL, SyntheticFeedIdentifier.defaultNewsletterFeedURL)
		XCTAssertEqual(parsedItem.uniqueID, "<issue-42@weekly.example.com>")
		XCTAssertEqual(parsedItem.authors?.first?.name, "阮一峰周刊")

		let html = try XCTUnwrap(parsedItem.contentHTML)
		XCTAssertTrue(html.contains("Hello 世界!"))
		XCTAssertTrue(html.contains("data:image/png;base64,"))
		XCTAssertFalse(html.contains("track.substack.com"))
		XCTAssertFalse(html.contains("width=\"600\""))
		XCTAssertFalse(html.contains("width:600px"))
		XCTAssertFalse(html.contains("bgcolor"))
		XCTAssertTrue(html.contains("background-color:#fff"))
	}

	func testIMAPSyncServiceIncrementalFlowWithMockServer() async throws {
		let sampleEML = """
		From: Stratechery <ben@stratechery.com>\r
		To: reader+sub@example.com\r
		Subject: Weekly Update\r
		Date: Mon, 23 Nov 2026 10:00:00 +0000\r
		Message-ID: <stratechery-99@stratechery.com>\r
		Content-Type: text/html; charset=utf-8\r
		\r
		<p>Deep analysis of Apple silicon.</p>
		"""
		let sampleBytes = Data(sampleEML.utf8)

		let mock = MockIMAPTransport(sampleUID: 105, samplePayload: sampleBytes)
		let service = IMAPNewsletterSyncService()
		let config = IMAPNewsletterConfig(
			isEnabled: true,
			host: " imap.gmail.com\n",
			port: 993,
			username: " reader@example.com\t\n",
			recipientFilter: " reader+sub@example.com \r\n",
			mailbox: "INBOX",
			initialSyncDays: 30
		)

		let referenceDate = ISO8601DateFormatter().date(from: "2026-11-24T12:00:00Z")!
		let result = try await service.sync(
			config: config,
			password: " abcd efgh\tijkl\nmnop ",
			cursor: IMAPSyncCursor(uidValidity: 42, lastSyncedUID: 100),
			transport: mock,
			referenceDate: referenceDate
		)

		XCTAssertEqual(result.fetchedCount, 1)
		XCTAssertEqual(result.cursor.uidValidity, 42)
		XCTAssertEqual(result.cursor.lastSyncedUID, 105)
		XCTAssertEqual(result.items.count, 1)

		let item = try XCTUnwrap(result.items.first)
		XCTAssertEqual(item.title, "Weekly Update")
		XCTAssertEqual(item.uniqueID, "<stratechery-99@stratechery.com>")
		XCTAssertEqual(item.authors?.first?.name, "Stratechery")
		XCTAssertEqual(item.contentHTML?.contains("Deep analysis of Apple silicon."), true)

		let sentCommands = await mock.sentCommands
		XCTAssertTrue(sentCommands.contains(where: { $0.contains("LOGIN \"reader@example.com\" \"abcdefghijklmnop\"") }))
		XCTAssertTrue(sentCommands.contains(where: { $0.contains("EXAMINE \"INBOX\"") }))
		XCTAssertTrue(sentCommands.contains(where: { $0.contains("UID SEARCH UID 101:* SINCE 25-Oct-2026 OR TO \"reader+sub@example.com\" HEADER Delivered-To \"reader+sub@example.com\"") }))
		XCTAssertTrue(sentCommands.contains(where: { $0.contains("UID FETCH 105 (UID BODY.PEEK[])") }))
		XCTAssertFalse(sentCommands.contains(where: { $0.contains("STORE") || $0.contains("EXPUNGE") || $0.contains("\\Deleted") }))
	}

	func testInputSanitizerStripsSpacesTabsNewlinesAndInvisibleChars() {
		XCTAssertEqual(
			IMAPInputSanitizer.sanitizeEmailAddress("  reader+sub@example.com\t\r\n "),
			"reader+sub@example.com"
		)
		XCTAssertEqual(
			IMAPInputSanitizer.sanitizeEmailAddress("\u{200B}user \t@example.com\u{00A0}\n"),
			"user@example.com"
		)
		XCTAssertEqual(
			IMAPInputSanitizer.sanitizeAppPassword(" abcd efgh\tijkl\nmnop \r\n"),
			"abcdefghijklmnop"
		)
		XCTAssertEqual(
			IMAPInputSanitizer.sanitizeAppPassword("ab12 cd34\tef56\ngh78"),
			"ab12cd34ef56gh78"
		)
	}

	func testIMAPSyncFiltersOutMessagesOlderThanSelectedSyncPeriod() async throws {
		let oldEML = """
		From: Archive Digest <archive@example.com>\r
		To: reader+sub@example.com\r
		Subject: Old Issue From 90 Days Ago\r
		Date: Tue, 25 Aug 2026 10:00:00 +0000\r
		Message-ID: <old-issue@example.com>\r
		Content-Type: text/html; charset=utf-8\r
		\r
		<p>Very old newsletter.</p>
		"""
		let mock = MockIMAPTransport(sampleUID: 210, samplePayload: Data(oldEML.utf8))
		let service = IMAPNewsletterSyncService()
		let config = IMAPNewsletterConfig(
			isEnabled: true,
			host: "imap.gmail.com",
			port: 993,
			username: "reader@example.com",
			recipientFilter: "reader+sub@example.com",
			mailbox: "Newsletters",
			initialSyncDays: 30
		)

		let referenceDate = ISO8601DateFormatter().date(from: "2026-11-24T12:00:00Z")!
		let result = try await service.sync(
			config: config,
			password: "abcd efgh ijkl mnop",
			cursor: IMAPSyncCursor(uidValidity: 42, lastSyncedUID: 200),
			transport: mock,
			referenceDate: referenceDate
		)

		// Cursor advances past old UID so it is not fetched repeatedly, but item is excluded.
		XCTAssertEqual(result.cursor.lastSyncedUID, 210)
		XCTAssertTrue(result.items.isEmpty)
	}

	func testIMAPConfigDecodesLegacyJSONWithoutAutoSyncField() throws {
		let legacyJSON = """
		{"isEnabled":true,"host":"imap.gmail.com","port":993,"username":"u@gmail.com","mailbox":"INBOX","initialSyncDays":14,"maxMessagesPerSync":50,"markAsReadOnServer":false}
		"""
		let decoded = try JSONDecoder().decode(IMAPNewsletterConfig.self, from: Data(legacyJSON.utf8))
		XCTAssertTrue(decoded.isEnabled)
		XCTAssertEqual(decoded.syncPeriod, .days14)
		XCTAssertTrue(decoded.autoSyncOnRefresh)
	}
}

private actor MockIMAPTransport: IMAPTransport {
	private var pendingChunks = [Data]()
	private(set) var sentCommands = [String]()
	private let sampleUID: UInt32
	private let samplePayload: Data

	init(sampleUID: UInt32, samplePayload: Data) {
		self.sampleUID = sampleUID
		self.samplePayload = samplePayload
	}

	func connect() async throws {
		pendingChunks.append(Data("* OK Gimap ready for requests\r\n".utf8))
	}

	func send(_ data: Data) async throws {
		let command = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
		sentCommands.append(command)
		let parts = command.split(separator: " ", maxSplits: 1)
		let tag = String(parts[0])
		let verb = parts.count > 1 ? String(parts[1]) : ""

		if verb.hasPrefix("LOGIN") {
			pendingChunks.append(Data("\(tag) OK Success\r\n".utf8))
		} else if verb.hasPrefix("EXAMINE") {
			let resp = "* 12 EXISTS\r\n* OK [UIDVALIDITY 42] UIDs valid\r\n\(tag) OK [READ-ONLY] EXAMINE completed\r\n"
			pendingChunks.append(Data(resp.utf8))
		} else if verb.hasPrefix("UID SEARCH") {
			let resp = "* SEARCH \(sampleUID)\r\n\(tag) OK SEARCH completed\r\n"
			pendingChunks.append(Data(resp.utf8))
		} else if verb.hasPrefix("UID FETCH") {
			var packet = Data("* 1 FETCH (UID \(sampleUID) BODY[] {\(samplePayload.count)}\r\n".utf8)
			packet.append(samplePayload)
			packet.append(Data(")\r\n\(tag) OK Success\r\n".utf8))
			pendingChunks.append(packet)
		} else if verb.hasPrefix("LOGOUT") {
			pendingChunks.append(Data("* BYE LOGOUT Requested\r\n\(tag) OK 73 good day\r\n".utf8))
		}
	}

	func receiveChunk() async throws -> Data {
		if pendingChunks.isEmpty {
			return Data()
		}
		return pendingChunks.removeFirst()
	}

	func close() async {}
}
