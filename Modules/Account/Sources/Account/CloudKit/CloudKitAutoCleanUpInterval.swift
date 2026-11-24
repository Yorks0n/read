//
//  CloudKitAutoCleanUpInterval.swift
//  Account
//

import Foundation

/// How often iCloud CloudKit article content & obsolete read status records are automatically cleaned up.
/// Raw value is in days; `0` means manual cleanup only.
public enum CloudKitAutoCleanUpInterval: Int, CaseIterable, Identifiable, Codable, Sendable {
	case daily = 1
	case every3Days = 3
	case weekly = 7
	case every14Days = 14
	case monthly = 30
	case manual = 0

	public var id: Int { rawValue }

	public var timeInterval: TimeInterval? {
		guard rawValue > 0 else {
			return nil
		}
		return TimeInterval(rawValue) * 24 * 60 * 60
	}

	public var displayName: String {
		switch self {
		case .daily:
			return NSLocalizedString("Daily", comment: "CloudKit auto cleanup daily")
		case .every3Days:
			return NSLocalizedString("Every 3 Days", comment: "CloudKit auto cleanup every 3 days")
		case .weekly:
			return NSLocalizedString("Weekly", comment: "CloudKit auto cleanup weekly")
		case .every14Days:
			return NSLocalizedString("Every 14 Days", comment: "CloudKit auto cleanup every 14 days")
		case .monthly:
			return NSLocalizedString("Monthly", comment: "CloudKit auto cleanup monthly")
		case .manual:
			return NSLocalizedString("Manual Only", comment: "CloudKit auto cleanup manual only")
		}
	}
}
