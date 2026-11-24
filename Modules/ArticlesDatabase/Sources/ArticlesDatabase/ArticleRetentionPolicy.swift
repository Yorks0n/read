//
//  ArticleRetentionPolicy.swift
//  ArticlesDatabase
//

import Foundation

/// How long RSS articles are kept in the local database before automatic pruning.
/// Raw value is in days; `0` means keep forever.
public enum ArticleRetentionPeriod: Int, CaseIterable, Identifiable, Codable, Sendable {
	case days1 = 1
	case days3 = 3
	case days7 = 7
	case days14 = 14
	case days30 = 30
	case days60 = 60
	case days90 = 90
	case days180 = 180
	case days365 = 365
	case forever = 0

	public var id: Int { rawValue }

	public var isForever: Bool {
		self == .forever
	}

	public static let readCases: [ArticleRetentionPeriod] = [
		.days1, .days3, .days7, .days14, .days30, .days60, .days90, .days180, .days365, .forever
	]

	public static let unreadCases: [ArticleRetentionPeriod] = [
		.days7, .days14, .days30, .days60, .days90, .days180, .days365, .forever
	]

	public func cutoffDate(relativeTo referenceDate: Date = Date()) -> Date? {
		guard rawValue > 0 else {
			return nil
		}
		return referenceDate.addingTimeInterval(-TimeInterval(rawValue) * 24 * 60 * 60)
	}

	public var displayName: String {
		switch self {
		case .days1:
			return NSLocalizedString("1 Day", comment: "Article retention 1 day")
		case .days3:
			return NSLocalizedString("3 Days", comment: "Article retention 3 days")
		case .days7:
			return NSLocalizedString("7 Days", comment: "Article retention 7 days")
		case .days14:
			return NSLocalizedString("14 Days", comment: "Article retention 14 days")
		case .days30:
			return NSLocalizedString("30 Days", comment: "Article retention 30 days")
		case .days60:
			return NSLocalizedString("60 Days", comment: "Article retention 60 days")
		case .days90:
			return NSLocalizedString("90 Days", comment: "Article retention 90 days")
		case .days180:
			return NSLocalizedString("180 Days", comment: "Article retention 180 days")
		case .days365:
			return NSLocalizedString("1 Year", comment: "Article retention 1 year")
		case .forever:
			return NSLocalizedString("Forever", comment: "Article retention forever")
		}
	}
}

/// Retention policy for RSS articles, inspired by News Explorer's defaults:
/// keep unread articles forever, keep read articles for 30 days.
/// Starred articles and synthetic feeds (Read Later / Newsletters / Trash) are always preserved.
public struct ArticleRetentionPolicy: Equatable, Codable, Sendable {

	public static let unreadRetentionDaysKey = "nnw.articleRetention.unreadDays"
	public static let readRetentionDaysKey = "nnw.articleRetention.readDays"

	public static let `default` = ArticleRetentionPolicy(unreadRetention: .forever, readRetention: .days30)

	public var unreadRetention: ArticleRetentionPeriod
	public var readRetention: ArticleRetentionPeriod

	public init(unreadRetention: ArticleRetentionPeriod = .forever, readRetention: ArticleRetentionPeriod = .days30) {
		self.unreadRetention = unreadRetention
		self.readRetention = readRetention
	}

	/// Current persisted policy stored in `UserDefaults.standard`.
	/// Safe to read from database queues.
	public static var current: ArticleRetentionPolicy {
		get {
			let defaults = UserDefaults.standard
			let unread: ArticleRetentionPeriod
			if defaults.object(forKey: unreadRetentionDaysKey) != nil {
				unread = ArticleRetentionPeriod(rawValue: defaults.integer(forKey: unreadRetentionDaysKey)) ?? .forever
			} else {
				unread = .forever
			}

			let read: ArticleRetentionPeriod
			if defaults.object(forKey: readRetentionDaysKey) != nil {
				read = ArticleRetentionPeriod(rawValue: defaults.integer(forKey: readRetentionDaysKey)) ?? .days30
			} else {
				read = .days30
			}

			return ArticleRetentionPolicy(unreadRetention: unread, readRetention: read)
		}
		set {
			let defaults = UserDefaults.standard
			defaults.set(newValue.unreadRetention.rawValue, forKey: unreadRetentionDaysKey)
			defaults.set(newValue.readRetention.rawValue, forKey: readRetentionDaysKey)
		}
	}

	/// Returns true when an article should remain in the database under this policy.
	public func shouldRetain(read: Bool, starred: Bool, isSynthetic: Bool, dateArrived: Date, referenceDate: Date = Date()) -> Bool {
		if starred || isSynthetic {
			return true
		}
		let period = read ? readRetention : unreadRetention
		guard let cutoff = period.cutoffDate(relativeTo: referenceDate) else {
			return true
		}
		return dateArrived >= cutoff
	}

	/// Minimum number of days to retain orphaned status rows so pruned articles still
	/// present in slow-moving RSS feeds are not re-imported as new unread items.
	public var minimumStatusRetentionDays: Int {
		max(180, readRetention.rawValue, unreadRetention.rawValue)
	}
}
