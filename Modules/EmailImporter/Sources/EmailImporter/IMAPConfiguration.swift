//
//  IMAPConfiguration.swift
//  EmailImporter
//

import Foundation

/// Input sanitization helpers for IMAP account fields so accidentally copied spaces,
/// tabs, newlines, or invisible characters never break login or filtering.
public enum IMAPInputSanitizer {

	private static let invisibleCharacters = CharacterSet(charactersIn: "\u{200B}\u{200C}\u{200D}\u{FEFF}\u{00A0}")
	private static let strippedCharacters = CharacterSet.whitespacesAndNewlines.union(invisibleCharacters)

	/// Removes all spaces, tabs, newlines, and invisible whitespace from an email address.
	public static func sanitizeEmailAddress(_ raw: String) -> String {
		stripWhitespaceAndInvisibles(raw)
	}

	/// Removes all spaces, tabs, newlines, and invisible whitespace from an IMAP hostname.
	public static func sanitizeHost(_ raw: String) -> String {
		stripWhitespaceAndInvisibles(raw)
	}

	/// Removes all spaces, tabs, newlines, and invisible whitespace from an app-specific password
	/// (e.g. 16-character alphanumeric passwords formatted in 4-character groups).
	public static func sanitizeAppPassword(_ raw: String) -> String {
		stripWhitespaceAndInvisibles(raw)
	}

	private static func stripWhitespaceAndInvisibles(_ raw: String) -> String {
		String(raw.unicodeScalars.filter { !strippedCharacters.contains($0) })
	}
}

public enum IMAPSyncPeriod: Int, CaseIterable, Identifiable, Codable, Sendable {
	case days7 = 7
	case days14 = 14
	case days30 = 30
	case days60 = 60
	case days90 = 90
	case days180 = 180

	public var id: Int { rawValue }

	public var displayName: String {
		switch self {
		case .days7:
			return NSLocalizedString("Last 7 Days", comment: "IMAP sync period 7 days")
		case .days14:
			return NSLocalizedString("Last 14 Days", comment: "IMAP sync period 14 days")
		case .days30:
			return NSLocalizedString("Last 30 Days", comment: "IMAP sync period 30 days")
		case .days60:
			return NSLocalizedString("Last 60 Days", comment: "IMAP sync period 60 days")
		case .days90:
			return NSLocalizedString("Last 90 Days", comment: "IMAP sync period 90 days")
		case .days180:
			return NSLocalizedString("Last 180 Days", comment: "IMAP sync period 180 days")
		}
	}

	public static func nearest(forDays days: Int) -> IMAPSyncPeriod {
		if let exact = IMAPSyncPeriod(rawValue: days) {
			return exact
		}
		return allCases.min { abs($0.rawValue - days) < abs($1.rawValue - days) } ?? .days30
	}
}

public enum IMAPServerPreset: String, CaseIterable, Identifiable, Sendable {
	case gmail
	case icloud
	case outlook
	case fastmail
	case qq
	case netease163
	case custom

	public var id: String { rawValue }

	public var displayName: String {
		switch self {
		case .gmail:
			return "Gmail"
		case .icloud:
			return "iCloud Mail"
		case .outlook:
			return "Outlook / Office 365"
		case .fastmail:
			return "Fastmail"
		case .qq:
			return "QQ Mail"
		case .netease163:
			return "163 Mail"
		case .custom:
			return NSLocalizedString("Custom", comment: "Custom IMAP server preset")
		}
	}

	public var host: String? {
		switch self {
		case .gmail: return "imap.gmail.com"
		case .icloud: return "imap.mail.me.com"
		case .outlook: return "outlook.office365.com"
		case .fastmail: return "imap.fastmail.com"
		case .qq: return "imap.qq.com"
		case .netease163: return "imap.163.com"
		case .custom: return nil
		}
	}

	public var port: UInt16 {
		993
	}

	public static func matching(host: String, port: UInt16) -> IMAPServerPreset {
		let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		for preset in allCases where preset != .custom {
			if preset.host == normalized && preset.port == port {
				return preset
			}
		}
		return .custom
	}
}

public struct IMAPNewsletterConfig: Codable, Equatable, Sendable {
	public var isEnabled: Bool
	public var host: String
	public var port: UInt16
	public var username: String
	/// Optional recipient address filter, e.g. "xxx+sub@gmail.com".
	/// When non-empty, IMAP search filters messages matching TO or Delivered-To.
	public var recipientFilter: String?
	/// Target mailbox or Gmail label, e.g. "INBOX" or "Newsletters".
	public var mailbox: String
	/// Sync period in days — only emails received within this window are synced (both initial and incremental).
	public var initialSyncDays: Int
	/// Maximum messages fetched per refresh cycle to keep sync responsive on iOS.
	public var maxMessagesPerSync: Int
	/// If true, fetched emails are marked as Seen on the IMAP server. Defaults to false (read-only EXAMINE + BODY.PEEK[]).
	public var markAsReadOnServer: Bool
	/// If true, newsletters automatically sync when refreshing accounts/feeds.
	public var autoSyncOnRefresh: Bool

	public var syncPeriod: IMAPSyncPeriod {
		get { IMAPSyncPeriod.nearest(forDays: initialSyncDays) }
		set { initialSyncDays = newValue.rawValue }
	}

	public init(
		isEnabled: Bool = false,
		host: String = "imap.gmail.com",
		port: UInt16 = 993,
		username: String = "",
		recipientFilter: String? = nil,
		mailbox: String = "INBOX",
		initialSyncDays: Int = 30,
		maxMessagesPerSync: Int = 50,
		markAsReadOnServer: Bool = false,
		autoSyncOnRefresh: Bool = true
	) {
		self.isEnabled = isEnabled
		self.host = host
		self.port = port
		self.username = username
		self.recipientFilter = recipientFilter
		self.mailbox = mailbox
		self.initialSyncDays = initialSyncDays
		self.maxMessagesPerSync = maxMessagesPerSync
		self.markAsReadOnServer = markAsReadOnServer
		self.autoSyncOnRefresh = autoSyncOnRefresh
	}

	private enum CodingKeys: String, CodingKey {
		case isEnabled
		case host
		case port
		case username
		case recipientFilter
		case mailbox
		case initialSyncDays
		case maxMessagesPerSync
		case markAsReadOnServer
		case autoSyncOnRefresh
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
		self.host = try container.decodeIfPresent(String.self, forKey: .host) ?? "imap.gmail.com"
		self.port = try container.decodeIfPresent(UInt16.self, forKey: .port) ?? 993
		self.username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
		self.recipientFilter = try container.decodeIfPresent(String.self, forKey: .recipientFilter)
		self.mailbox = try container.decodeIfPresent(String.self, forKey: .mailbox) ?? "INBOX"
		self.initialSyncDays = try container.decodeIfPresent(Int.self, forKey: .initialSyncDays) ?? 30
		self.maxMessagesPerSync = try container.decodeIfPresent(Int.self, forKey: .maxMessagesPerSync) ?? 50
		self.markAsReadOnServer = try container.decodeIfPresent(Bool.self, forKey: .markAsReadOnServer) ?? false
		self.autoSyncOnRefresh = try container.decodeIfPresent(Bool.self, forKey: .autoSyncOnRefresh) ?? true
	}
}

public struct IMAPSyncCursor: Codable, Equatable, Sendable {
	public var uidValidity: UInt32
	public var lastSyncedUID: UInt32

	public init(uidValidity: UInt32, lastSyncedUID: UInt32) {
		self.uidValidity = uidValidity
		self.lastSyncedUID = lastSyncedUID
	}
}

public enum EmailImportError: Error, LocalizedError, Sendable {
	case invalidConfiguration(String)
	case connectionFailed(String)
	case authenticationFailed(String)
	case protocolError(String)
	case invalidMIME(String)

	public var errorDescription: String? {
		switch self {
		case .invalidConfiguration(let message):
			return "Invalid IMAP configuration: \(message)"
		case .connectionFailed(let message):
			return "IMAP connection failed: \(message)"
		case .authenticationFailed(let message):
			return "IMAP authentication failed: \(message)"
		case .protocolError(let message):
			return "IMAP protocol error: \(message)"
		case .invalidMIME(let message):
			return "Failed to parse email message: \(message)"
		}
	}
}
